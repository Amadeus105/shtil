// Мост к ядру на Rust: JSON туда, JSON обратно.
let wasm, browser;
const encoder = new TextEncoder(), decoder = new TextDecoder();

export async function start(url) {
  const bytes = await (await fetch(url)).arrayBuffer();
  wasm = (await WebAssembly.instantiate(bytes, {})).instance.exports;
  browser = wasm.shtil_new();
}

export function call(command) {
  const input = encoder.encode(JSON.stringify({ now: Date.now(), ...command }));
  const at = wasm.shtil_alloc(input.length);
  new Uint8Array(wasm.memory.buffer, at, input.length).set(input);
  const reply = wasm.shtil_call(browser, at, input.length);
  wasm.shtil_dealloc(at, input.length);
  // Память могла вырасти во время вызова, поэтому буфер берём заново.
  const size = new DataView(wasm.memory.buffer).getUint32(reply, true);
  const text = decoder.decode(new Uint8Array(wasm.memory.buffer, reply + 4, size));
  wasm.shtil_dealloc(reply, size + 4);
  return JSON.parse(text);
}
