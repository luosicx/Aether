let coreWasmPromise = null;

export async function loadCoreWasm() {
  if (!coreWasmPromise) {
    coreWasmPromise = Promise.all([
      import("../../wasm/aether_sse_bg.wasm"),
      import("../../wasm/aether_sse.js"),
    ])
      .then(async ([wasmModule, mod]) => {
        await mod.default(wasmModule.default);
        return mod;
      })
      .catch((error) => {
        coreWasmPromise = null;
        throw error;
      });
  }
  return coreWasmPromise;
}
