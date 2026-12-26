const MAX_WRONG_CODES = 10;
const WINDOW_MS = 60_000;
// Past it the oldest address is forgotten.
export const MAX_ADDRESSES = 1_000;

interface Window {
  start: number;
  wrongCodes: number;
}

export class Attempts {
  private readonly windows = new Map<string, Window>();

  get size(): number {
    return this.windows.size;
  }

  isBlocked(address: string, now: number): boolean {
    const window = this.open(address, now);
    return window !== undefined && window.wrongCodes >= MAX_WRONG_CODES;
  }

  fail(address: string, now: number): void {
    const window = this.open(address, now);
    if (window) {
      window.wrongCodes += 1;
      return;
    }
    this.windows.delete(address);
    if (this.windows.size >= MAX_ADDRESSES) {
      const [oldest] = this.windows.keys();
      this.windows.delete(oldest);
    }
    this.windows.set(address, { start: now, wrongCodes: 1 });
  }

  private open(address: string, now: number): Window | undefined {
    const window = this.windows.get(address);
    return window && now - window.start < WINDOW_MS ? window : undefined;
  }
}
