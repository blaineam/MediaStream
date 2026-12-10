# Security Audit

- **Last audit:** 2026-12-09 (AI-assisted, Claude, iterative loop)
- **Audited commit:** 946cb3806e99c5c967713598c6038fc190aa19eb
- **Result:** clean with accepted risks
- **Method:** see AUDIT-PROMPT.md template (checklist + fix-until-clean loop)

Secrets history (gitleaks, 165 commits): one hit, a test fixture cache key string in Tests, false positive. CI: workflows use read-only or job-scoped permissions, dispatch inputs go through env vars, third-party actions pinned to SHA.

## Findings fixed
| # | Severity | Area | Summary | Fix commit |
|---|----------|------|---------|------------|
| 1 | Low | Data exposure | About 200 bare print() calls logged media file names, paths and item details in release builds; a module-local print now emits only in DEBUG | 805bf4d |
| 3 | Low | Network | Download manager accepted any URL scheme; now http(s) only (file handled separately) | see git log |
| 4 | Low | Data exposure | Decrypted migration output and temp share PNGs written without file protection; now complete protection | see git log |
| 5 | Low | Header injection | Caller-supplied Authorization header in animated image load was not sanitised | see git log |
| 2 | Low | Path traversal | A host-supplied diskCacheKey containing a .. component could place a downloaded or encrypted file outside the cache directory; localURL now refuses such keys (regression test added) | 805bf4d |

## Accepted risks (do not re-raise)
- The local-video WKWebView fallback grants read access to the nearest common ancestor of the temp HTML and the video directory (never /); the HTML is built by the library with escaped values and JS is limited to the library's own player.
- TrustEvaluatingSession accepts a host-app trust evaluator for self-signed local HTTPS (Enter Space); default is the system evaluator when none is installed.
- The 2026-04-06 SECURITY_AUDIT.md findings were re-verified as still fixed (root-wide file read access removed, evaluateJavaScript inputs sanitised, decrypted temp files use complete file protection, header sanitising, actions pinned to SHA).

## Owner action required
- None. Closed 2026-12-10: animated-image fetches (256 MiB default) and downloads (64 GiB default) now have response size caps (`ResponseSizeLimit.maxAnimatedImageBytes` / `maxDownloadBytes`), enforced by session-level delegates (`CappedData`, `CappedDownload`; per-task delegates were verified NOT to be consulted by the async APIs) that cancel as soon as the declared or received size passes the cap, plus a post-transfer backstop. Tests: ResponseSizeLimitTests.

## History
| Date | Commit | Passes | Result |
|------|--------|--------|--------|
| 2026-12-09 | 946cb38 | 2 | clean with accepted risks |
| 2026-12-09 | 2299da8 | 2 (second independent pass) | clean with accepted risks |
