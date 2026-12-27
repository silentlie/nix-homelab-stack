# HaGeZi feed cache

This service mirrors the plain wildcard domain lists from
[HaGeZi](https://github.com/hagezi/dns-blocklists/tree/main/wildcard)
([upstream license](https://github.com/hagezi/dns-blocklists/blob/main/LICENSE)).
Technitium Advanced Blocking reads one domain per line from `blockListUrls`.
List bodies and upstream attribution headers are preserved. Keep port 8080
private to the resolver network. The service accepts no writes or URL parameters.

| Path | Source file | Coverage |
| --- | --- | --- |
| /pro.txt | pro-onlydomains.txt | Ads, trackers, telemetry and some threats |
| /tif.txt | tif-onlydomains.txt | Additional malware, phishing and scam protection |
| /nsfw.txt | nsfw-onlydomains.txt | Adult sites |
| /gambling.txt | gambling-onlydomains.txt | Gambling |

Lists overlap. A domain stays blocked if another enabled list includes it.
Upstream downloads run independently of device selections. The service
doesn't receive DNS queries or device addresses. Budget for all four lists
on the resolver and monitor memory as they grow.

## Operation and recovery

Use a persistent writable `/data` directory owned by the service user.
Allow at least 320 MiB for four lists and one download in progress.
The service checks each feed daily and retries failures hourly.
Technitium refreshes its copy separately, so updates can take another
resolver refresh interval to appear.

* `GET /healthy` returns HTTP 200 when all lists are valid and fresh. A
  missing list, 48 hours without a successful check, or a publication age
  over 72 hours returns 503. Alert on prolonged unhealthy container status.
* `GET /status` always returns HTTP 200 with per-feed readiness, staleness,
  entry counts, and Unix times for publication and validation. A failed
  refresh adds `failed_at` until success or service restart.
* A rejected update leaves the previous file available even if stale.
  Downloads must match the expected title and declared domain count,
  contain at least 50,000 valid entries, and stay within 64 MiB.
  Publication dates cannot regress or be over 72 hours old. The service
  rejects drops exceeding 30% and replaces files atomically after validation.
  These checks cannot detect every false positive or compromised upstream.
* Check service logs, outbound HTTPS to `raw.githubusercontent.com`, clock,
  storage, file ownership and upstream format before intervening. Never
  clear the cache to fix an upstream outage. After a restart each cached
  file is revalidated before use. Missing or corrupt files return 503 until
  successfully fetched. To recover during an outage, stop the cache, restore
  verified `*.txt` files from a volume snapshot preserving timestamps and
  ownership, then restart it. Verify readiness and a test DNS lookup.

Run `python -B -m unittest discover` from this directory for offline tests.
