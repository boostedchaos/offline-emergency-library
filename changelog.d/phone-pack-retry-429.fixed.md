- **The phone-pack builder retries a rate-limited download.** Since #238 it stopped at the
  first HTTP 4xx, including 408 (timeout) and 429 (too many requests), which pass on their
  own. Those two are now retried like a 5xx; 404 and the other 4xx still fail at once.
  _[@shloksangwan](https://github.com/shloksangwan) - PR #329._
