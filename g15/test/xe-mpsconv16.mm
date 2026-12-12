// xe-mpsconv16 (12/12): MPSCNNConvolution 3x3 com imagens fp16 (o caminho do Winograd fundido fp16 do plugin da Intel no
// Graphics 0.4.6), conferida contra a CPU. Uso: xe-mpsconv16 [W H ci co k s]  (sem argumentos: uma bateria de casos).
// Compilar: clang++ -std=c++17 -fobjc-arc -O2 -arch x86_64 -framework Foundation -framework Metal -framework MetalPerformanceShaders xe-mpsconv16.mm -o xe-mpsconv16 && codesign -f -s - xe-mpsconv16
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <vector>
#include <math.h>
#include <stdlib.h>
static id<MTLDevice> dev; static id<MTLCommandQueue> q;
// Pesos em fp16 por data source (como o Espresso do Vision): XE_PESOS16=1. Neuron ReLU fundido: XE_RELU=1.
@interface Pesos16 : NSObject <MPSCNNConvolutionDataSource>
@property MPSCNNConvolutionDescriptor *d; @property std::vector<__fp16> *w; @property std::vector<float> *b;
@end
@implementation Pesos16
- (MPSDataType)dataType { return MPSDataTypeFloat16; }
- (MPSCNNConvolutionDescriptor *)descriptor { return self.d; }
- (void *)weights { return self.w->data(); }
- (float *)biasTerms { return self.b->data(); }
- (BOOL)load { return YES; }
- (void)purge {}
- (NSString *)label { return @"pesos16"; }
- (id)copyWithZone:(NSZone *)z { return self; }
@end
static int caso(int W, int H, int ci, int co, int k, int s) {
    srand(W * 7 + ci * 3 + co + k); std::vector<float> in((size_t)W * H * ci), w((size_t)co * k * k * ci), b(co);
    for (auto &v : in) v = (float)(__fp16)((rand() % 2000) / 1000.0f - 1.0f); for (auto &v : w) v = ((rand() % 2000) / 1000.0f - 1.0f) * 0.1f; for (auto &v : b) v = (rand() % 200) / 1000.0f - 0.1f;
    int ow = (W - 1) / s + 1, oh = (H - 1) / s + 1;
    MPSImage *si = [[MPSImage alloc] initWithDevice:dev imageDescriptor:[MPSImageDescriptor imageDescriptorWithChannelFormat:MPSImageFeatureChannelFormatFloat16 width:W height:H featureChannels:ci]];
    MPSImage *di = [[MPSImage alloc] initWithDevice:dev imageDescriptor:[MPSImageDescriptor imageDescriptorWithChannelFormat:MPSImageFeatureChannelFormatFloat16 width:ow height:oh featureChannels:co]];
    std::vector<__fp16> h(in.size()); for (size_t i = 0; i < in.size(); i++) h[i] = (__fp16)in[i];
    [si writeBytes:h.data() dataLayout:MPSDataLayoutHeightxWidthxFeatureChannels imageIndex:0];
    MPSCNNConvolutionDescriptor *d = [MPSCNNConvolutionDescriptor cnnConvolutionDescriptorWithKernelWidth:k kernelHeight:k inputFeatureChannels:ci outputFeatureChannels:co]; d.strideInPixelsX = s; d.strideInPixelsY = s;
    if (getenv("XE_RELU")) { d.fusedNeuronDescriptor = [MPSNNNeuronDescriptor cnnNeuronDescriptorWithType:MPSCNNNeuronTypeReLU]; }
    static std::vector<__fp16> w16; static std::vector<float> bb; static Pesos16 *ds; MPSCNNConvolution *c;
    if (getenv("XE_PESOS16")) { w16.assign(w.size(), 0); for (size_t i = 0; i < w.size(); i++) { w16[i] = (__fp16)w[i]; w[i] = (float)w16[i]; } bb = b;
        ds = [Pesos16 new]; ds.d = d; ds.w = &w16; ds.b = &bb; c = [[MPSCNNConvolution alloc] initWithDevice:dev weights:ds]; }
    else c = [[MPSCNNConvolution alloc] initWithDevice:dev convolutionDescriptor:d kernelWeights:w.data() biasTerms:b.data() flags:MPSCNNConvolutionFlagsNone];
    if (getenv("XE_ACC16")) c.accumulatorPrecisionOption = MPSNNConvolutionAccumulatorPrecisionOptionHalf; // XE_ACC16=1: acumulador fp16
    c.edgeMode = MPSImageEdgeModeZero; c.offset = (MPSOffset){0, 0, 0}; // centro da janela em (x*s, y*s), bordas zero
    for (int r = 0; r < 2; r++) { id<MTLCommandBuffer> cb = [q commandBuffer]; [c encodeToCommandBuffer:cb sourceImage:si destinationImage:di]; [cb commit]; [cb waitUntilCompleted]; }
    std::vector<__fp16> o((size_t)ow * oh * co); [di readBytes:o.data() dataLayout:MPSDataLayoutHeightxWidthxFeatureChannels imageIndex:0];
    long bad = 0, zeros = 0, nans = 0; double maxe = 0; int shown = 0; std::vector<long> porX(8, 0), porY(8, 0), porOc(co, 0); int TX = (ow + 5) / 6, TY = (oh + 5) / 6, NB = (co + 15) / 16; std::vector<long> mapa((size_t)TX * TY * NB, 0);
    for (int y = 0; y < oh; y++) for (int x = 0; x < ow; x++) for (int oc = 0; oc < co; oc++) {
        double acc = b[oc];
        for (int ky = 0; ky < k; ky++) for (int kx = 0; kx < k; kx++) { int iy = y * s + ky - k / 2, ix = x * s + kx - k / 2; if (iy < 0 || ix < 0 || iy >= H || ix >= W) continue;
            for (int ic = 0; ic < ci; ic++) acc += (double)w[(((size_t)oc * k + ky) * k + kx) * ci + ic] * in[((size_t)iy * W + ix) * ci + ic]; }
        if (getenv("XE_RELU") && acc < 0) acc = 0;
        double g = (double)o[((size_t)y * ow + x) * co + oc]; if (g != g) nans++; if (g == 0 && fabs(acc) > 0.05) zeros++;
        double e = fabs(g - acc); if (e > maxe || e != e) maxe = e;
        if (!(e <= (getenv("XE_ACC16") ? 6e-2 + 3e-2 * fabs(acc) : 2e-2 + 1e-2 * fabs(acc)))) { bad++; porX[x % 8]++; porY[y % 8]++; porOc[oc]++; mapa[((size_t)(oc / 16) * TY + y / 6) * TX + x / 6]++; if (shown++ < 4 && getenv("XE_DETALHE")) printf("    (y=%d,x=%d,oc=%d) GPU %.4f esperado %.4f\n", y, x, oc, g, acc); } }
    printf("conv %dx%d s%d %dx%dx%d -> %dx%dx%d fp16: errados %ld de %zu (zeros %ld, NaN %ld), erro max %.3g %s\n", k, k, s, W, H, ci, ow, oh, co, bad, o.size(), zeros, nans, maxe, bad ? "FALHA" : "ok");
    if (bad && getenv("XE_DETALHE")) { printf("    por x%%8:"); for (long v : porX) printf(" %ld", v); printf(" | por y%%8:"); for (long v : porY) printf(" %ld", v); printf("\n    canais de saida com erro:"); int n = 0; for (int i = 0; i < co && n < 24; i++) if (porOc[i]) { printf(" %d:%ld", i, porOc[i]); n++; } printf("\n"); }
    if (bad && getenv("XE_MAPA")) for (int nb = 0; nb < NB; nb++) { long t = 0; for (int i = 0; i < TX * TY; i++) t += mapa[(size_t)nb * TX * TY + i]; if (!t) continue; // XE_MAPA=1: blocos 6x6 x grupos de 16 canais (. limpo, # bloco todo errado, 1-9 parcial)
        printf("    canais %d-%d (%ld errados):\n", nb * 16, nb * 16 + 15, t);
        for (int ty = 0; ty < TY; ty++) { printf("      "); for (int tx = 0; tx < TX; tx++) { long v = mapa[((size_t)nb * TY + ty) * TX + tx]; int cap = 36 * 16; printf("%c", v == 0 ? '.' : v >= cap * 9 / 10 ? '#' : (char)('1' + (int)(v * 9 / cap))); } printf("\n"); } }
    return bad ? 1 : 0; }
int main(int argc, char **argv) { @autoreleasepool { setvbuf(stdout, NULL, _IONBF, 0);
    for (id<MTLDevice> d in MTLCopyAllDevices()) if ([d.name containsString:@"Intel"]) dev = d; if (!dev) { printf("sem Intel\n"); return 1; } q = [dev newCommandQueue];
    if (argc >= 7) return caso(atoi(argv[1]), atoi(argv[2]), atoi(argv[3]), atoi(argv[4]), atoi(argv[5]), atoi(argv[6]));
    int f = 0; int casos[][6] = {{64,64,16,32,3,1},{64,64,32,32,3,1},{128,128,32,64,3,1},{56,56,64,64,3,1},{30,30,128,128,3,1},{64,64,32,32,1,1},{65,65,32,32,3,2}};
    for (auto &c : casos) f += caso(c[0], c[1], c[2], c[3], c[4], c[5]); printf("%d casos com falha\n", f); return f ? 3 : 0; } }
