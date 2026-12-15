# G15 layer for WhateverXe Graphics

Patches used on a Dell G15 5530 (Core i5-13450HX, Raptor Lake-HX UHD Graphics `8086:A78B` rev 4, macOS Tahoe 26.7.2 `25G332`),
applied **on top of the unmodified WhateverXe Graphics 0.4.4 package**. The payloads in this repository are the upstream
ones; nothing here changes the package. Pair it with the WEX fork
[rodgod-rr/WhateverXe `g15-deep-idle`](https://github.com/rodgod-rr/WhateverXe/tree/g15-deep-idle).

Requirements: AMFI disabled (`amfi_get_out_of_my_way=1`). The patched bundles are re-signed ad hoc, so AMFIPass alone is
not enough. Every script checks the original bytes first and stops if they differ (other package or macOS build).

## Use

```bash
sudo installer -pkg WhateverXe-Graphics-0.4.4.pkg -target /   # upstream release
sudo bash g15/tools/aplicar.sh                                # all patches below; then restart
bash g15/tools/aplicar.sh estado                              # what is applied
```

Reinstalling or updating the Graphics package undoes the patches: run `aplicar.sh` again.

## Patches

| Where | Offset | What | Script |
|---|---|---|---|
| VA driver | `0x1336f3`, `0x130e84` | NULL checks in image conversion (VTPixelTransferSession, #23/#96) | `macos-patch-wex-va.sh` |
| VA driver | `0x228358` | H.264 hardware decode fix: Tahoe passes a structure as SetParam key 6; the decoder stored it as a per-slice array and corrupted slice 1 | `macos-patch-wex-va.sh avcfix` |
| VA driver | `0x24361f`, `0x24364f`, `0x16017`, `0x16020` | FairPlay (Apple Music protected content): look for the TGL VAME instead of ICL; only key 7 of SetDriverParameter passes | `macos-patch-wex-va.sh avcfix-vame-k7` |
| VAME | new bundle | `AppleIntelTGLGraphicsVAME.bundle` (AppleIntelMEVA 16.0.32, binary sha256 `677d73e17af59813…`) | `macos-vame-instalar.sh` |
| VA driver | `0x786fc4` | Removes the yuv2/NV12 video processing output whose MEDIA_OBJECT never finishes (App Store / TV app freeze, WhateverXe #81) | `macos-va-vp81.sh` |
| MTL driver | `impostor.dylib` | Stencil read through a texture view returns garbage (white blocks in 3D apps): shim that copies the stencil; source `stencilfix.mm` | `macos-wex-stencilfix/` |
| Compiler adapter | `0xe0a` (0.4.4), `0x1176` (0.4.6) | Accept compute pipelines with non-default optional state ("Xe compiler unsupported compute state": Unity, Blender EEVEE): the IGC compiles them with the default values | `macos-patch-wex-cstate.sh` |
| MTL driver | `0x3904a` | Compute INTERFACE_DESCRIPTOR: binding-table prefetch count 31 → 0. Entries past the real ones are leftovers from earlier kernels; the hardware prefetches them and faults on freed pages (CAT_ERROR in GPGPU_WALKER, Vision/`mediaanalysisd` bursts). Cause 2 of WhateverXe #239 | `macos-mtl-btprefetch.sh` |
| MTL driver | `0x378a5`, `0x3795f`, `0x38e26`–`0x38e5b` | Wa_1607854226: compute STATE_BASE_ADDRESS programmed in 3D mode, then PIPE_CONTROL + PIPELINE_SELECT GPGPU (as Mesa does on TGL/ADL/RPL) | `macos-mtl-sba3d.sh` |
| MTL driver | `0x597fc` | Fused Winograd selector: the fp16 and fp16_anyneuron variants return "not supported", so the plugin keeps the fp32 fused kernel and uses the regular convolutions for fp16 layers (the fp16 fused kernels give wrong results on TGL/ADL; Vision OCR read nothing) | `macos-mtl-wino16-sel.sh` |
| MTL driver | `0x38e37`, `0x38e3a`, `0x38e3b` | After the compute STATE_BASE_ADDRESS (on top of `sba3d`): the PIPE_CONTROL also invalidates the state, constant, texture and instruction caches and flushes the HDC pipeline, as Mesa does after every SBA | `macos-mtl-sbainval.sh` |
| MTL driver | `0x38c8c` | Compute preamble (L3, PIPELINE_SELECT, STATE_BASE_ADDRESS) on every dispatch instead of only when the transport is new or a heap changed: batches without SBA kept base addresses of heaps the kernel driver had already freed (CAT_ERROR in GPGPU_WALKER under heavy compute) | `macos-mtl-sbasempre.sh` (superseded by `macos-mtl-ooo.sh`, 15/12; `aplicar.sh` removes it) |
| MTL driver | `Info.plist` | `MPSIntelOutOfOrderDispatchEnable` 1 → 0. With it on, the MPS plugin marks dispatches concurrent and `ChalExecuteKernel` clears their barrier: groups of compute walkers run overlapped with no PIPE_CONTROL between them (31% of the Vision dispatches). Off, every MPS dispatch gets the CS stall + flush after the walker, like the serial path. Replaces the preamble-on-every-dispatch at a fraction of the cost | `macos-mtl-ooo.sh` |

The Metal command-buffer leak (WhateverXe #47) is fixed by Graphics 0.4.4 itself. Do **not** use the older two-byte
`0x7ed87` patch: it frees the POSH buffer even while the queue still uses it, which can hang the GPU.

The VAME bundle is an Apple binary and is not included. It comes from sgiammori/NootedGreen (`sle_Internal/sle`); put it
in `g15/downloads/vame/` before running `aplicar.sh`. Without it the video driver is set to `avcfix` (hardware decode
without FairPlay).

To rebuild the stencil shim on the Mac: `bash g15/tools/macos-wex-stencilfix/build-mac.sh`.

## Binding-table prefetch (12 Dec)

On this machine, Vision (8 parallel document requests, 10 min) on Graphics 0.4.6 with the Intel MPS plugin on
(`MPSIntelCNNConvolutionWinogradFusedEnable=0`, see below) gave CAT_ERROR bursts of 100–300 within 1.3–3 min in four
runs in a row. With `macos-mtl-btprefetch.sh`: 612 s, 243 requests, 0 CAT, same speed (~20 s per 8 requests). It matches
the replay A/B by gupaixao (host scheduler, 3/3 → 0/3) and the decoder analysis by 91270 on Tiger Lake (#239).

## Fused Winograd fp16 (12 Dec)

With `MPSIntelCNNConvolutionWinogradFusedEnable=1`, Vision OCR (`VNRecognizeTextRequest`) found 0 lines. Test:
`g15/test/xe-mpsconv16.mm` (MPS 3x3 convolution on fp16 images against the CPU; `XE_ACC16=1` picks the fp16 fused kernel,
`XE_RELU=1` the anyneuron one, `XE_MAPA=1` maps the errors per 6x6 tile).

- `fused_winograd_conv_6x3_fp16` (SIMD16) declares 8 KB of SLM, like the fp32 SIMD8 kernel. With 64+ input channels,
  whole 6x6 tiles come out wrong at random places, 4k–15k values per run, independent of GPU load. Declaring 32 KB
  (patch-token field at `0x3ed19f`, and `0x3bf76b` for anyneuron) makes it stable; only the half-accumulation error is left.
- `fused_winograd_conv_6x3_fp16_anyneuron` never applies the neuron (negatives come out of a ReLU): it is the only one
  with patch token 38 (private memory), which the driver's token decoder ignores.
- Even at 32 KB the OCR still read nothing. With `macos-mtl-wino16-sel.sh` (fp16 variants out of the fused selector,
  fp32 fused kept) the OCR reads both lines (confidence 1.00, 3/3), with the fused Winograd **on**.

## Compute state base addresses under heavy load (13 Dec)

With the fixes above, CAT_ERROR in `GPGPU_WALKER` still came back once several Vision jobs ran at once (XeGuC scheduler 3,
which keeps the desktop fluid under this load). The faulting addresses were in driver heaps that had been unmapped from
35 ms to 10 s earlier and never appeared in a submission. Two differences from Mesa in `BuildPreambleCmds`:

- the STATE_BASE_ADDRESS is only emitted for a new transport or when the packet marks a heap change; other dispatches run
  with the base addresses left in the context, while the kernel driver moves these heaps between submissions;
- after the SBA, the state, constant, texture and instruction caches are not invalidated.

`macos-mtl-sbasempre.sh` emits the preamble on every dispatch and `macos-mtl-sbainval.sh` adds the invalidation (both need
`macos-mtl-sba3d.sh`). Results on this machine, XeGuC 0.2.0 scheduler 3:

| Load | Before | After |
|---|---|---|
| 5 Vision jobs + 4K video (Safari) + Prime Video (Chrome) | 10 CAT, 37 context resets, 3 recoveries | 0 / 0 / 0 (14 min) |
| 10 Vision jobs at once | CAT after ~7 min, then panic | 0 CAT (13 min) |
| 10 Vision jobs, GuC preemption timeout 5 s (XeGuC 0.2.0 beta 2) | 11 context resets without CAT | 0 / 0 / 0 (13 min) |

Cost: one CS stall and a few more commands per compute dispatch. No visible slowdown in these runs.

Update 15/12: measuring the driver under lldb showed that the heaps were always in the submission's resource list, so the
preamble on every dispatch was not protecting them. What it did change was the MPS "out of order" dispatch groups:
with `MPSIntelOutOfOrderDispatchEnable` = 1 the driver clears the barrier of those dispatches, and the preamble put a CS
stall back between them. Turning the key off (`macos-mtl-ooo.sh`) gives the same serialization without the pipeline
switch, L3 and SBA on every dispatch:

| Load (XeGuC scheduler 3, 2 priority bands) | sbasempre | ooo, no sbasempre |
|---|---|---|
| 5 Vision jobs, ~10.5 min | 0 CAT, 0 resets, 1 engine failure, 173 requests; window animations slightly slow | 0 CAT, 0 resets, 0 engine failures, 200 requests; animations smooth |
