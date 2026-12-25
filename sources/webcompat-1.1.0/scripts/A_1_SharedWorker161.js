/* Apple FB11723920 / WebKit 247147 compatibility mitigation for Safari 16.1. */
try {
  delete window.SharedWorker;
} catch (e) {
  try {
    Object.defineProperty(window, "SharedWorker", { value: undefined, configurable: true, writable: true });
  } catch (_) {}
}
