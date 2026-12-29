// Runs before the compiled Dart. workerd lacks the schedulers dart2js looks
// for, and its fallback is a timer: two messages could then interleave.
globalThis.self ??= globalThis;
globalThis.scheduleImmediate = (callback) => queueMicrotask(callback);
