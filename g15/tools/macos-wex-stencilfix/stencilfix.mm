// stencilfix: correcao dos quadrados brancos do 3D na UHD do G15 (WhateverXe + driver Metal TGL da Apple), para todo app.
// Causa (testes 49-52, 04/11): ler o stencil de uma Depth32Float_Stencil8 (ou Depth24Unorm_Stencil8) por uma VIEW de
// formato X32_Stencil8/X24_Stencil8 num shader devolve dados errados (o dado escrito esta certo: teste de stencil e blit
// leem certo; a view de uma COPIA por blit tambem). O Unity (nb3d) faz isso nas areas de luz/reflexo.
//
// Vai no lugar do impostor.dylib do AppleIntelTGLGraphicsMTLDriver.bundle (o driver o carrega por @loader_path em todo
// processo que usa Metal na UHD); o original vira impostor-real.dylib e e reexportado inteiro (LC_REEXPORT_DYLIB).
// Modo em /Library/G15-uhd/stencilfix.conf (uma palavra; sem o arquivo = copy):
//   copy   a view de stencil devolvida e de uma copia-sombra da textura, atualizada por blit no fim de cada passe de
//          render que escreve nela (o contorno provado no nb3d, teste 52)
//   noopt  cria as texturas de profundidade+stencil com allowGPUOptimizedContents = NO (sem compressao); sem custo,
//          vale se o teste NOOPT do xe-depthstencil der certo
//   both   os dois     off   nada (so registra que carregou)
// skipasm (06/11): o plugin Intel do MPS (AppleIntelTGLGraphicsMTLDriver) compila ~600 bibliotecas de kernel a partir de fonte que usam __asm("air.convert...");
//   o compilador do macOS 26 as REJEITA ("illegal string literal in 'asm'"), todas falham (~12 ms cada, ~7 s no total, a cada processo que usa MPS CNN, ex.: OCR do Vision) e o MPS cai nos kernels genericos.
//   Aqui essas compilacoes falham NA HORA, sem tentar: OCR de ~8 s para ~1,4 s, mesmo resultado. Vale tambem para processos do sistema (Preview, Fotos, mediaanalysisd), menos o WindowServer.
//   Desligar: echo off > /Library/G15-uhd/skipasm.conf (padrao: ligado). NAO reescrever o __asm para compilar: os kernels compilam mas o OCR devolve 0 linhas.
// simdlog (10/12, bloco 2 do plano do WEX Graphics): com "on" em /Library/G15-uhd/simdlog.conf, registra cada kernel que o driver
//   decodifica (decodeKernelBinary 0x4615d, igual no 0.4.4 e no 0.4.6: kernels do MPS pre-compilados e os compilados de MSL):
//   nome, largura SIMD escolhida pelo compilador (CHAL_DECODED_BINARY_INFO+0x268) e +0x26c/0x270/0x274. Um registro por nome.
//   Gancho por salto no inicio da funcao (confere os 17 bytes do prologo antes). Nunca no WindowServer/loginwindow.
//   Ler: log show --last 15m --style compact --predicate 'subsystem == "com.g15.stencilfix"' | grep simdlog
// Log: log show --last 10m --predicate 'subsystem == "com.g15.stencilfix"' --style compact
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <os/log.h>
#include <atomic>
#include <mach-o/dyld.h>

static os_log_t lg;
static bool doCopy, doNoopt;
static std::atomic<long> nSkip{0};
static std::atomic<long> nShadow{0}, nCopies{0}, nNoopt{0};

static bool dsFormat(MTLPixelFormat f) { return f == MTLPixelFormatDepth32Float_Stencil8 || f == MTLPixelFormatDepth24Unorm_Stencil8; }
static bool stencilView(MTLPixelFormat f) { return f == MTLPixelFormatX32_Stencil8 || f == MTLPixelFormatX24_Stencil8; }

// troca o metodo so nesta classe (se for herdado, acrescenta um override que chama o original)
static void hook(Class c, SEL s, id (^mk)(IMP)) {
    if (!c) return;
    Method m = class_getInstanceMethod(c, s);
    if (!m) { os_log(lg, "stencilfix: %{public}s sem %{public}s", class_getName(c), sel_getName(s)); return; }
    IMP o = method_getImplementation(m);
    class_replaceMethod(c, s, imp_implementationWithBlock(mk(o)), method_getTypeEncoding(m));
}

static const void *kShadow = &kShadow, *kSrc = &kSrc, *kCB = &kCB;

// copia-sombra com o mesmo tipo/fatias/mips (o Unity usa 2D e 2DArray de 1 fatia); multisample e textura de buffer ficam de fora
static id<MTLTexture> shadowFor(id<MTLTexture> t) {
    id<MTLTexture> sh = objc_getAssociatedObject(t, kShadow);
    if (sh) return sh;
    MTLTextureType ty = t.textureType;
    bool ok = (ty == MTLTextureType2D || ty == MTLTextureType2DArray || ty == MTLTextureTypeCube || ty == MTLTextureTypeCubeArray)
              && t.sampleCount == 1 && !t.buffer && !t.parentTexture;
    if (!ok) { os_log(lg, "stencilfix: PULADA %lux%lu fmt %lu tipo %lu amostras %lu fatias %lu pai %d buffer %d", (unsigned long)t.width,
                      (unsigned long)t.height, (unsigned long)t.pixelFormat, (unsigned long)ty, (unsigned long)t.sampleCount,
                      (unsigned long)t.arrayLength, t.parentTexture != nil, t.buffer != nil); return nil; }
    MTLTextureDescriptor *d = [MTLTextureDescriptor new];
    d.textureType = ty; d.pixelFormat = t.pixelFormat; d.width = t.width; d.height = t.height; d.depth = t.depth;
    d.arrayLength = t.arrayLength; d.mipmapLevelCount = t.mipmapLevelCount; d.sampleCount = 1;
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView;
    d.storageMode = MTLStorageModePrivate;
    sh = [t.device newTextureWithDescriptor:d];
    if (sh) { objc_setAssociatedObject(t, kShadow, sh, OBJC_ASSOCIATION_RETAIN); ++nShadow; }
    os_log(lg, "stencilfix: copia-sombra %lux%lu fmt %lu tipo %lu fatias %lu mips %lu %{public}s (total %ld)", (unsigned long)t.width,
           (unsigned long)t.height, (unsigned long)t.pixelFormat, (unsigned long)ty, (unsigned long)t.arrayLength,
           (unsigned long)t.mipmapLevelCount, sh ? "ok" : "FALHOU", nShadow.load());
    return sh;
}

static void installSkipAsm() {
    Class dev = objc_getClass("MTLIGAccelDevice"); if (!dev) { os_log(lg, "stencilfix: skipasm: sem MTLIGAccelDevice em %{public}s", getprogname()); return; }
    SEL s = @selector(newLibraryWithSource:options:compilerTask:error:);
    hook(dev, s, ^id(IMP o) { return ^id(id self, NSString *src, id opts, id task, NSError **err) {
        if (src && [src containsString:@"__asm(\"air.convert"]) {
            long c = ++nSkip; if (c == 1 || c % 200 == 0) os_log(lg, "stencilfix: skipasm: %ld compilacoes puladas em %{public}s", c, getprogname());
            if (err) *err = [NSError errorWithDomain:@"com.g15.stencilfix" code:1 userInfo:@{NSLocalizedDescriptionKey: @"stencilfix: __asm(air.convert) nao compila no macOS 26 (pulado)"}];
            return nil; }
        return ((id (*)(id, SEL, id, id, id, NSError **))o)(self, s, src, opts, task, err); }; });
}

// leakfix (06/11): o driver TGL 16.0.32 vaza 72 KB por command buffer. -[MTLIGAccelCommandBuffer initWithQueue:...] aloca um buffer
// POSH proprio (new 0x12010) quando o command buffer e o unico ativo e a fila nao tem o compartilhado (queue.m_pPoshUsedAsTarget
// nunca e preenchido), mas deixa m_isOnlyActiveCommandBuffer = 1; o dealloc so libera com o flag 0. Embrulhamos o dealloc e liberamos
// o buffer orfao antes (seguro: o buffer compartilhado da fila nunca existe, entao o ponteiro e sempre do proprio command buffer).
// Desligar: echo off > /Library/G15-uhd/leakfix.conf (reabra os apps).
static IMP gLeakDealloc; static ptrdiff_t oPosh = -1, oOnly = -1; static std::atomic<long> nLeakFreed{0};
static void leakFixDealloc(__unsafe_unretained id self, SEL sel) {
    char *b = (char *)(__bridge void *)self; void **pp = (void **)(b + oPosh);
    if (*pp && *(unsigned char *)(b + oOnly)) { operator delete(*pp); *pp = nullptr; if (++nLeakFreed == 1) os_log(lg, "stencilfix: leakfix liberou o 1o buffer POSH em %{public}s", getprogname()); }
    ((void (*)(id, SEL))gLeakDealloc)(self, sel); }
static void installLeakFix() {
    NSString *c = [[NSString stringWithContentsOfFile:@"/Library/G15-uhd/leakfix.conf" encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (c && [c isEqualToString:@"off"]) { os_log(lg, "stencilfix: leakfix desligado (leakfix.conf)"); return; }
    Class cb = objc_getClass("MTLIGAccelCommandBuffer"); if (!cb) { os_log(lg, "stencilfix: leakfix: sem MTLIGAccelCommandBuffer"); return; }
    Ivar a = class_getInstanceVariable(cb, "_pPoshUsedAsTarget"), o = class_getInstanceVariable(cb, "m_isOnlyActiveCommandBuffer");
    Method m = class_getInstanceMethod(cb, sel_registerName("dealloc"));
    if (!a || !o || !m || !ivar_getTypeEncoding(o) || ivar_getTypeEncoding(o)[0] != 'B') { os_log(lg, "stencilfix: leakfix: ivars/dealloc nao conferem, nao instalado"); return; }
    oPosh = ivar_getOffset(a); oOnly = ivar_getOffset(o); gLeakDealloc = method_setImplementation(m, (IMP)leakFixDealloc);
    os_log(lg, "stencilfix: leakfix instalado em %{public}s (posh +%td, only +%td)", getprogname(), oPosh, oOnly); }
static void install() {
    Class tex = objc_getClass("MTLIGAccelTexture"), cbc = objc_getClass("MTLIGAccelCommandBuffer"),
          rec = objc_getClass("MTLIGAccelRenderCommandEncoder"), dev = objc_getClass("MTLIGAccelDevice");
    os_log(lg, "stencilfix: carregado em %{public}s (copy %d, noopt %d; classes %d%d%d%d)", getprogname(), doCopy, doNoopt,
           tex != nil, cbc != nil, rec != nil, dev != nil);
    if (doNoopt && dev) {
        SEL s = @selector(newTextureWithDescriptor:);
        hook(dev, s, ^id(IMP o) { return ^id(id self, MTLTextureDescriptor *d) {
            if (d && dsFormat(d.pixelFormat) && (d.usage & (MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView)) &&
                d.allowGPUOptimizedContents) {
                MTLTextureDescriptor *dd = [d copy]; dd.allowGPUOptimizedContents = NO;
                if (++nNoopt <= 8) os_log(lg, "stencilfix: noopt %lux%lu fmt %lu", (unsigned long)d.width, (unsigned long)d.height, (unsigned long)d.pixelFormat);
                return ((id (*)(id, SEL, id))o)(self, s, dd);
            }
            return ((id (*)(id, SEL, id))o)(self, s, d); }; });
    }
    if (!doCopy || !tex || !cbc || !rec) return;
    SEL v1 = @selector(newTextureViewWithPixelFormat:);
    hook(tex, v1, ^id(IMP o) { return ^id(id self, MTLPixelFormat f) {
        id<MTLTexture> t = self;
        if (dsFormat(t.pixelFormat) && stencilView(f)) {
            os_log(lg, "stencilfix: view %lu->%lu %lux%lu", (unsigned long)t.pixelFormat, (unsigned long)f, (unsigned long)t.width, (unsigned long)t.height);
            if (id<MTLTexture> sh = shadowFor(t)) return ((id (*)(id, SEL, MTLPixelFormat))o)(sh, v1, f); }
        return ((id (*)(id, SEL, MTLPixelFormat))o)(self, v1, f); }; });
    SEL v2 = @selector(newTextureViewWithPixelFormat:textureType:levels:slices:);
    hook(tex, v2, ^id(IMP o) { return ^id(id self, MTLPixelFormat f, MTLTextureType ty, NSRange l, NSRange sl) {
        id<MTLTexture> t = self;
        if (dsFormat(t.pixelFormat) && stencilView(f)) {
            os_log(lg, "stencilfix: view2 %lu->%lu tipo %lu %lux%lu", (unsigned long)t.pixelFormat, (unsigned long)f, (unsigned long)ty, (unsigned long)t.width, (unsigned long)t.height);
            if (id<MTLTexture> sh = shadowFor(t)) return ((id (*)(id, SEL, MTLPixelFormat, MTLTextureType, NSRange, NSRange))o)(sh, v2, f, ty, l, sl); }
        return ((id (*)(id, SEL, MTLPixelFormat, MTLTextureType, NSRange, NSRange))o)(self, v2, f, ty, l, sl); }; });
    SEL rs = @selector(renderCommandEncoderWithDescriptor:);
    hook(cbc, rs, ^id(IMP o) { return ^id(id self, MTLRenderPassDescriptor *d) {
        id enc = ((id (*)(id, SEL, id))o)(self, rs, d);
        id<MTLTexture> t = d.depthAttachment.texture ?: d.stencilAttachment.texture;
        if (t && !objc_getAssociatedObject(t, kShadow) && t.parentTexture) t = t.parentTexture;  // passe por view (fatia/mip)
        if (enc && t && objc_getAssociatedObject(t, kShadow)) {
            objc_setAssociatedObject(enc, kSrc, t, OBJC_ASSOCIATION_RETAIN);
            objc_setAssociatedObject(enc, kCB, self, OBJC_ASSOCIATION_ASSIGN);
        }
        return enc; }; });
    SEL ee = @selector(endEncoding);
    hook(rec, ee, ^id(IMP o) { return ^void(id self) {
        ((void (*)(id, SEL))o)(self, ee);
        id<MTLTexture> src = objc_getAssociatedObject(self, kSrc);
        if (!src) return;
        id<MTLTexture> sh = objc_getAssociatedObject(src, kShadow);
        id<MTLCommandBuffer> cb = objc_getAssociatedObject(self, kCB);
        objc_setAssociatedObject(self, kSrc, nil, OBJC_ASSOCIATION_RETAIN);
        if (sh && cb) { id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder]; [bl copyFromTexture:src toTexture:sh]; [bl endEncoding];
            long c = ++nCopies; if (c == 1 || c % 500 == 0) os_log(lg, "stencilfix: %ld copias por blit", c); } }; });
}


#include <dlfcn.h>
#include <sys/mman.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mutex>
#include <set>
#include <string>
static void *simdTramp;
static std::mutex simdMx; static std::set<std::string> *simdSeen;
static uint64_t simdHook(void *hdr, void *dev, void *info, void *stats) {
    uint64_t r = ((uint64_t (*)(void *, void *, void *, void *))simdTramp)(hdr, dev, info, stats);
    if (!hdr || !info) return r;
    const uint8_t *h = (const uint8_t *)hdr; uint32_t nl = *(const uint32_t *)(h + 0xC);
    char nm[100]; size_t k = 0;
    for (uint32_t i = 0; i < nl && i < 200 && k < sizeof nm - 1; i++) { char c = (char)h[0x28 + i]; if (!c) break; nm[k++] = (c >= 32 && c < 127) ? c : '?'; }
    nm[k] = 0; const uint8_t *in = (const uint8_t *)info;
    uint32_t simd = *(const uint32_t *)(in + 0x268), a = *(const uint32_t *)(in + 0x26c), b = *(const uint32_t *)(in + 0x270), c2 = *(const uint32_t *)(in + 0x274);
    { std::lock_guard<std::mutex> g(simdMx); if (!simdSeen) simdSeen = new std::set<std::string>; if (!simdSeen->insert(nm).second) return r; }
    os_log(lg, "simdlog: %{public}s SIMD %u | 26c %u 270 %u 274 %u | ret %llu", nm, simd, a, b, c2, (unsigned long long)r);
    if (getenv("G15_SIMDLOG")) fprintf(stderr, "simdlog: %s SIMD %u | 26c %u 270 %u 274 %u | ret %llu\n", nm, simd, a, b, c2, (unsigned long long)r);
    return r;
}
static std::atomic<bool> simdDone{false};
static void installSimdLogNow();
static void simdAddImage(const struct mach_header *, intptr_t) { if (!simdDone) installSimdLogNow(); }
static void installSimdLog() { installSimdLogNow(); if (!simdDone) _dyld_register_func_for_add_image(simdAddImage); }
static void installSimdLogNow() {
    static std::mutex onceMx; std::lock_guard<std::mutex> g(onceMx); if (simdDone) return;
    static const uint8_t pro[17] = {0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x53,0x48,0x83,0xec,0x28};
    uint8_t *f = (uint8_t *)dlsym(RTLD_DEFAULT, "_Z18decodeKernelBinaryPN7iOpenCL23SKernelBinaryHeaderGen9EP16MTLIGAccelDevicePN10CHAL_INTEL24CHAL_DECODED_BINARY_INFOEP26MTLIGCompilerStatisticsRec");
    if (getenv("G15_SIMDLOG")) fprintf(stderr, "simdlog: procura %p\n", f);
    if (!f) return;   // driver ainda nao carregado: tenta de novo a cada imagem nova
    simdDone = true;
    if (memcmp(f, pro, sizeof pro)) { os_log(lg, "simdlog: prologo diferente, nada feito"); return; }
    uint8_t *t = (uint8_t *)mmap(nullptr, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (t == MAP_FAILED) { os_log(lg, "simdlog: mmap falhou"); return; }
    memcpy(t, pro, sizeof pro); t[17] = 0xFF; t[18] = 0x25; memset(t + 19, 0, 4); uint64_t back = (uint64_t)(f + sizeof pro); memcpy(t + 23, &back, 8);
    if (mprotect(t, 4096, PROT_READ | PROT_EXEC)) { os_log(lg, "simdlog: mprotect do trampolim falhou"); return; }
    simdTramp = t;
    mach_vm_address_t pg = (mach_vm_address_t)f & ~(mach_vm_address_t)0xFFF; mach_vm_size_t len = ((mach_vm_address_t)f + 32 - pg + 0xFFF) & ~(mach_vm_size_t)0xFFF;
    if (mach_vm_protect(mach_task_self(), pg, len, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) { os_log(lg, "simdlog: vm_protect falhou"); return; }
    uint8_t j[17]; j[0] = 0xFF; j[1] = 0x25; memset(j + 2, 0, 4); uint64_t to = (uint64_t)&simdHook; memcpy(j + 6, &to, 8); j[14] = j[15] = j[16] = 0x90;
    memcpy(f, j, sizeof j);
    mach_vm_protect(mach_task_self(), pg, len, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
    os_log(lg, "simdlog: ligado em %p", f); if (getenv("G15_SIMDLOG")) fprintf(stderr, "simdlog: ligado em %p\n", f);
}

__attribute__((constructor)) static void init() { @autoreleasepool {
    lg = os_log_create("com.g15.stencilfix", "fix");
    // seguranca: nada em processos do sistema (WindowServer etc.): um erro aqui nao pode derrubar a tela
    char exe[1024]; uint32_t n = sizeof exe;
    NSString *sk = [[NSString stringWithContentsOfFile:@"/Library/G15-uhd/skipasm.conf" encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    bool skipAsm = !(sk && [sk isEqualToString:@"off"]);
    bool sysUi = _NSGetExecutablePath(exe, &n) == 0 && (strstr(exe, "WindowServer") || strstr(exe, "loginwindow"));
    n = sizeof exe; if (!sysUi) installLeakFix();
    { NSString *sl = [[NSString stringWithContentsOfFile:@"/Library/G15-uhd/simdlog.conf" encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
      if (!sysUi && ((sl && [sl isEqualToString:@"on"]) || getenv("G15_SIMDLOG"))) installSimdLog(); }
    if (_NSGetExecutablePath(exe, &n) == 0 && (!strncmp(exe, "/System/", 8) || !strncmp(exe, "/usr/", 5))) {
        // processo do sistema: so o skipasm (barato e sem efeito colateral), e nunca no WindowServer
        if (skipAsm && !strstr(exe, "WindowServer") && !strstr(exe, "loginwindow")) installSkipAsm();
        return; }
    if (skipAsm) installSkipAsm();
    NSString *m = [NSString stringWithContentsOfFile:@"/Library/G15-uhd/stencilfix.conf" encoding:NSUTF8StringEncoding error:nil];
    m = [m stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"copy";
    if (!m.length) m = @"copy";
    doCopy = [m isEqualToString:@"copy"] || [m isEqualToString:@"both"];
    doNoopt = [m isEqualToString:@"noopt"] || [m isEqualToString:@"both"];
    install();
} }
