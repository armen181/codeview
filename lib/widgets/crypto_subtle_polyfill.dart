/// JavaScript polyfill for `crypto.subtle.digest` (SHA-256 only).
///
/// WebCrypto (`crypto.subtle`) is only exposed in SECURE contexts
/// (HTTPS/localhost). The opencode web UI is served over plain HTTP on a
/// LAN, and its file-attachment flow hashes the picked file with
/// `crypto.subtle.digest("SHA-256", ...)` — without this polyfill the
/// upload silently fails (desktop Chrome needs
/// `--unsafely-treat-insecure-origin-as-secure` for the same reason; the
/// Android WebView has no equivalent flag).
///
/// Injected on every page load (reload-safe); the guard skips the
/// override when the real implementation is already present.
const String kCryptoSubtleSha256Polyfill = r'''
(() => {
  if (window.crypto && window.crypto.subtle &&
      typeof window.crypto.subtle.digest === 'function') {
    return;
  }
  var K = [0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,
           0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,
           0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,
           0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
           0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,
           0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,
           0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,
           0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
           0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,
           0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,
           0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2];
  function rotr(x, n) { return (x >>> n) | (x << (32 - n)); }
  function toBytes(input) {
    if (input instanceof Uint8Array) return input;
    if (input instanceof ArrayBuffer) return new Uint8Array(input);
    if (ArrayBuffer.isView(input)) {
      // Honor offset/length: hashing input.buffer wholesale would digest
      // the wrong slice for DataView / subarray() / offset typed arrays.
      return new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
    }
    throw new Error('digest: unsupported data type');
  }
  function sha256(input) {
    var bytes = toBytes(input);
    var len = bytes.length;
    var bitLen = len * 8;
    var paddedLen = ((((len + 1 + 8) >> 6) + 1) << 6);
    var padded = new Uint8Array(paddedLen);
    padded.set(bytes);
    padded[len] = 0x80;
    var dv = new DataView(padded.buffer);
    dv.setUint32(paddedLen - 8, Math.floor(bitLen / 0x100000000));
    dv.setUint32(paddedLen - 4, bitLen >>> 0);
    var h0 = 0x6a09e667, h1 = 0xbb67ae85, h2 = 0x3c6ef372, h3 = 0xa54ff53a;
    var h4 = 0x510e527f, h5 = 0x9b05688c, h6 = 0x1f83d9ab, h7 = 0x5be0cd19;
    var w = new Uint32Array(64);
    for (var i = 0; i < paddedLen; i += 64) {
      for (var t = 0; t < 16; t++) w[t] = dv.getUint32(i + t * 4);
      for (var t = 16; t < 64; t++) {
        var s0 = rotr(w[t - 15], 7) ^ rotr(w[t - 15], 18) ^ (w[t - 15] >>> 3);
        var s1 = rotr(w[t - 2], 17) ^ rotr(w[t - 2], 19) ^ (w[t - 2] >>> 10);
        w[t] = (w[t - 16] + s0 + w[t - 7] + s1) >>> 0;
      }
      var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
      for (var t = 0; t < 64; t++) {
        var S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        var ch = (e & f) ^ (~e & g);
        var t1 = (h + S1 + ch + K[t] + w[t]) >>> 0;
        var S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        var maj = (a & b) ^ (a & c) ^ (b & c);
        var t2 = (S0 + maj) >>> 0;
        h = g; g = f; f = e; e = (d + t1) >>> 0;
        d = c; c = b; b = a; a = (t1 + t2) >>> 0;
      }
      h0 = (h0 + a) >>> 0; h1 = (h1 + b) >>> 0; h2 = (h2 + c) >>> 0;
      h3 = (h3 + d) >>> 0; h4 = (h4 + e) >>> 0; h5 = (h5 + f) >>> 0;
      h6 = (h6 + g) >>> 0; h7 = (h7 + h) >>> 0;
    }
    var out = new Uint8Array(32);
    var outDv = new DataView(out.buffer);
    outDv.setUint32(0, h0); outDv.setUint32(4, h1);
    outDv.setUint32(8, h2); outDv.setUint32(12, h3);
    outDv.setUint32(16, h4); outDv.setUint32(20, h5);
    outDv.setUint32(24, h6); outDv.setUint32(28, h7);
    return out.buffer;
  }
  var subtle = {
    digest: function (algorithm, data) {
      var name = typeof algorithm === 'string'
          ? algorithm
          : (algorithm && algorithm.name);
      if (String(name).toLowerCase().replace('-', '') !== 'sha256') {
        // Never silently lie about the algorithm — reject like the real
        // WebCrypto would (NotSupportedError).
        return Promise.reject(
          new Error('digest: unsupported algorithm: ' + name));
      }
      try {
        return Promise.resolve(sha256(data));
      } catch (e) {
        return Promise.reject(e);
      }
    }
  };
  try {
    Object.defineProperty(window.crypto, 'subtle', {
      value: subtle, configurable: true
    });
  } catch (e) {
    try { window.crypto.subtle = subtle; } catch (_) {}
  }
})();
''';

/// Neutralizes the webview's top safe-area padding.
///
/// The app runs immersive fullscreen (no status bar), but Android still
/// reports the display-cutout inset (~94px) as a safe area, so pages that
/// pad by `env(safe-area-inset-top)` (opencode's root does) reserve a
/// dead strip at the top. This forces the Tailwind safe-area variables to
/// 0 and the opencode root padding to 0, so the page uses every pixel.
const String kSafeAreaTopFix = r'''
(() => {
  const style = document.createElement('style');
  style.textContent =
    ':root{--sat:0px !important;--sab:0px !important;' +
    '--saleft:0px !important;--saright:0px !important}' +
    // The opencode page puts the safe-area padding on an inner wrapper
    // (a direct child of #root), not on #root itself.
    '#root,#root>div{padding-top:0 !important}';
  document.head.appendChild(style);
})();
''';
