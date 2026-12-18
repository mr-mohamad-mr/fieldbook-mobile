"""Failed-login throttling.

A sliding window of failed attempts is kept per key. The login route uses two
keys for every attempt:

* ``acct:<email>`` stops password guessing against one account from many IPs;
* ``ip:<address>`` stops one client spraying many accounts.

Only failures count, so a user who types the right password is never slowed
down, and a successful login clears that account's failures. Once a key reaches
the limit, further attempts are refused with 429 (before the password is even
checked) until the oldest failure leaves the window.

State lives in process memory: enough for the single-process deployment in this
repository (one uvicorn worker, see the Dockerfile). Several workers or hosts
would each keep their own counts; a shared store such as Redis would be needed
there.
"""

from __future__ import annotations

import math
import threading
import time
from collections import deque
from collections.abc import Callable


class FailureLimiter:
    # Above this many tracked keys, expired entries are swept on the next failure
    # so a flood of distinct emails cannot grow memory without bound.
    MAX_KEYS = 10_000

    def __init__(self, max_failures: int, window_seconds: float, clock: Callable[[], float] = time.monotonic):
        if max_failures < 1:
            raise ValueError("max_failures must be at least 1")
        if window_seconds <= 0:
            raise ValueError("window_seconds must be positive")
        self.max_failures = max_failures
        self.window_seconds = window_seconds
        self._clock = clock
        self._failures: dict[str, deque[float]] = {}
        self._lock = threading.Lock()

    def _prune(self, key: str, now: float) -> deque[float] | None:
        q = self._failures.get(key)
        if q is None:
            return None
        cutoff = now - self.window_seconds
        while q and q[0] <= cutoff:
            q.popleft()
        if not q:
            del self._failures[key]
            return None
        return q

    def _sweep(self, now: float) -> None:
        for key in list(self._failures):
            self._prune(key, now)

    def retry_after(self, key: str) -> int:
        """Seconds until ``key`` may try again; 0 when it is not blocked."""
        with self._lock:
            now = self._clock()
            q = self._prune(key, now)
            if q is None or len(q) < self.max_failures:
                return 0
            # The attempt that unblocks is the one after the oldest counted failure expires.
            oldest_counted = q[len(q) - self.max_failures]
            return max(1, math.ceil(oldest_counted + self.window_seconds - now))

    def record_failure(self, key: str) -> None:
        with self._lock:
            now = self._clock()
            q = self._prune(key, now)
            if q is None:
                q = self._failures[key] = deque()
            q.append(now)
            if len(self._failures) > self.MAX_KEYS:
                self._sweep(now)
            # Never keep more history than the limit needs.
            while len(q) > self.max_failures:
                q.popleft()

    def reset(self, key: str | None = None) -> None:
        with self._lock:
            if key is None:
                self._failures.clear()
            else:
                self._failures.pop(key, None)

    def tracked_keys(self) -> int:
        with self._lock:
            return len(self._failures)
