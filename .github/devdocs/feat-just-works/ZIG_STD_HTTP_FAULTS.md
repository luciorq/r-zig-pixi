# Two faults in Zig's std.http client (proxies and timeouts)

Status on 2026-12-06: documented here, NOT reported upstream (user decision
of 2026-12-06: "document it well but no upstream reporting yet"). Both
faults are already known in Zig's tracker and are open there (see "Upstream
state"). Zig's project has a strict no-LLM policy for contributions, so a
future report or patch must be written by a person (see the same section).

Written by the fork session of the feat-just-works lane (decision P49 of
`PLAN.md`, finding F57) and placed here unchanged but for the paths. The
reproduction ran on omega; the lane's own session read the files and did not
run them again. `repro.sh` is the script as it ran there (its paths are that
host's).

Found by the download spike of the feat-just-works lane (R's downloads over
std.http, record F51; evidence directory `just-works/rzcurl/`, outside the
repository), then reproduced here with no R and no shim: one 22-line
Zig program and Zig's own `zig fetch`.

| | |
|---|---|
| Zig versions | 0.17.1 (release) and 0.18.0-dev.1452+1261d08ff; same result on both |
| Host | omega, linux x86_64 |
| Source file | `lib/std/http/Client.zig` (the lines quoted are the same in both versions) |
| Files | `zig-std-http/` beside this file: `repro.zig`, `sniff.py`, `repro.sh`, `repro.out` (the full output) |
| Not tested | Windows, macOS, a proxy given as `https://`, IPv6 |

## Summary

1. **https through a proxy does not work, and it sends the request in clear
   text.** With `https_proxy` (or `HTTPS_PROXY`) set to an ordinary
   `http://` proxy, the client opens the CONNECT tunnel and then sends the
   request as plain HTTP into it, never starting TLS. If the proxy refuses
   the CONNECT, the client sends the whole https request to the proxy as a
   plain proxy request. In both cases the path, the query and the
   `Authorization` header cross the network unencrypted, and the caller gets
   a normal-looking status (400 or 407) instead of an error.
2. **A connection has no time limit.** A server that accepts the connection
   and never answers the TLS handshake holds the client forever. A connect
   that gets no answer ends only at the kernel's own limit (133 s here).
   The client offers no working option for either.

What it means for this project:

- `zigbuild/tools/fetch.zig` (the build's downloader) uses this client and
  calls `initDefaultProxies` (fetch.zig:304). Behind an https proxy its
  downloads fail. Inferred from the same calls; fetch.zig itself was not run
  behind a proxy. Decision of 2026-12-06: the main session adds a guard, a
  clear error when an https download would go through a proxy.
- `zig fetch` and the package fetching of `zig build` fail the same way
  (measured for `zig fetch`).
- Base R keeps libcurl (decision of 2026-12-06); a download module on
  std.http is looked at again when Zig 0.18 is released.

## Fault 1: https through a proxy

### Reproduce

Nothing leaves the machine: the proxy is a local script and the target host
name is never resolved.

```sh
cd zig-std-http
zig build-exe repro.zig -OReleaseSafe
python3 -I sniff.py accept 28921 accept.log &   # a proxy that answers CONNECT with 200
python3 -I sniff.py refuse 28922 refuse.log &   # a proxy that answers CONNECT with 407

https_proxy=http://127.0.0.1:28921 ./repro 'https://target.invalid/private?query=1'
https_proxy=http://127.0.0.1:28922 ./repro 'https://target.invalid/private?query=1'
https_proxy=http://127.0.0.1:28921 zig fetch 'https://target.invalid/x.tar.gz'
```

`repro.zig` makes one GET with `std.http.Client`, `initDefaultProxies` and
`.headers = .{ .authorization = .{ .override = "Bearer SECRET-TOKEN" } }`.

### What happens

Case A, the proxy accepts the tunnel. The program prints
`status 400, 0 body bytes` and exits 0. The proxy's log:

```
[accept proxy] received:
    CONNECT target.invalid:443 HTTP/1.1
    host: target.invalid:443
    user-agent: zig/0.17.1 (std.http)
    connection: keep-alive
    accept-encoding: gzip, deflate
[accept proxy] first bytes inside the tunnel are NOT TLS: plain text:
    GET /private?query=1 HTTP/1.1
    host: target.invalid
    authorization: Bearer SECRET-TOKEN
    user-agent: zig/0.17.1 (std.http)
    connection: keep-alive
    accept-encoding: gzip, deflate
```

Against a real server the answer is that server's "plain HTTP sent to an
HTTPS port" page: `zig fetch` of a CRAN file through a forwarding proxy
gives `error: bad HTTP response code: '400 Bad Request'`
(`just-works/rzcurl/omega/zproxy/zp-0.17.1.out`, `zpm.out`).

Case B, the proxy refuses the tunnel (407). The program prints
`status 407, 0 body bytes` and exits 0. The proxy's log:

```
[refuse proxy] received:
    CONNECT target.invalid:443 HTTP/1.1
    host: target.invalid:443
    ...
[refuse proxy] received:
    GET https://target.invalid/private?query=1 HTTP/1.1
    host: target.invalid
    authorization: Bearer SECRET-TOKEN
    user-agent: zig/0.17.1 (std.http)
    connection: keep-alive
    accept-encoding: gzip, deflate
```

Also seen in both cases: the CONNECT request carries no
`proxy-authorization` header, so a proxy that needs a login can never accept
the tunnel (the spike ran this with credentials in the proxy URL:
`just-works/rzcurl/omega/results/fshim`, test 1g).

### What should happen

After a 200 answer to CONNECT the client starts TLS with the target host
inside the tunnel. After any other answer it fails with an error; it never
sends an https request as a plain proxy request. Credentials from the proxy
URL go with the CONNECT request. curl does all three.

### Where in the source (read, lines of 0.17.1)

- `connectProxied`, Client.zig:1533-1596. The connection to the proxy is
  made with `.protocol = proxy.protocol` (plain for an `http://` proxy).
  After the proxy answers 200 the function returns that same plain
  connection (`return connection;`). No TLS client is created for
  `proxied_host`.
- `connect`, Client.zig:1623-1633. When `connectProxied` fails with
  `error.TunnelNotSupported` (any answer but 200), the code goes on to
  "fall back to using the proxy as a normal http proxy": a plain connection
  to the proxy with `connection.proxied = true`, whatever the protocol of
  the target. For an https target that is the clear-text request of case B.
- `connectProxied` also sets `proxy.supports_connect = false` after a
  refused CONNECT, so later requests of the same client skip the tunnel and
  go to the fallback at once.
- The CONNECT request is built with no extra headers (Client.zig:1562-1569);
  `proxy.authorization` is written only for plain proxied requests
  (Client.zig:1083).

### A change that worked in the spike

`just-works/rzcurl/omega/results/vclient.patch` (88 lines added, 21 removed,
made by `just-works/rzcurl/mkvclient.py` against 0.17.1's Client.zig). The parts for this fault:
start TLS on the tunnel's stream after a 200; return
`error.ConnectionRefused` instead of the fallback when the target is https;
send `proxy-authorization` with CONNECT. With it, R's https downloads
through a proxy, with and without a proxy login, gave the same bytes as
libcurl (`just-works/rzcurl/omega/results/fvshim`). It is a spike's patch: linux only, one
proxy script, not reviewed.

### A guard for code that must stay on std as it is

Decide before connecting: an https URL, an https proxy set in the client
after `initDefaultProxies`, and a host that `no_proxy` does not exclude:
stop with an error that names the variable. Plain http through a proxy works
and needs no guard. (The spike's shim checked after connecting instead: a
proxy applies and the connection is not TLS, so the request is not sent.)

## Fault 2: no time limit on connecting

### Reproduce

```sh
python3 -I sniff.py mute 28923 mute.log &   # accepts, never sends a byte
python3 -I sniff.py full 28924 full.log &   # accept queue full: a connect gets no answer

time timeout 45  ./repro https://127.0.0.1:28923/
time timeout 300 ./repro http://127.0.0.1:28924/
```

### What happens

| Case | std.http (both versions) | curl 8.18.0 `--connect-timeout 5` |
|---|---|---|
| TLS handshake to a server that never answers | still waiting when killed at 45 s (inside R, the spike killed it at 40 s) | `Connection timed out after 5002 milliseconds` |
| TCP connect with no answer | `error: Timeout` after 133.1 s (0.17.1) and 134.4 s (0.18-dev): the kernel's limit | `Connection timed out after 5002 milliseconds` |

Inside R (the spike) the handshake case ignored `options(timeout=)` and
could not be interrupted with SIGINT; the process needed SIGKILL.

### Where in the source (read)

- `ConnectTcpOptions` has a field `timeout: Io.Timeout = .none`
  (Client.zig:1449), but `connectTcpOptions` (Client.zig:1452) never reads
  it: the connect call is `host.connect(io, port, .{ .mode = .stream })`
  (Client.zig:1467).
- Below it, the threaded Io has
  `if (options.timeout != .none) @panic("TODO implement netConnectIpPosix with timeout");`
  (Io/Threaded.zig:12515 in 0.17.1, 12568 in 0.18-dev) and the same for
  Windows, so passing the timeout through would panic today.
- `FetchOptions` and `RequestOptions` have no timeout field; the TLS
  handshake reads have no deadline.

### What worked in the spike

For the handshake only: `SO_RCVTIMEO` on the socket during the CONNECT
answer and the TLS handshake, cleared afterwards (in the same patch). R then
ended at its timeout (5.5 s for a 5 s limit). The TCP connect itself stayed
at 134 s; that needs a non-blocking connect in std.

## Upstream state (read on 2026-12-06; nothing was posted)

| Item | State | What it says |
|---|---|---|
| Issue 35294, "connectProxied does not upgrade connection to TLS after CONNECT tunnel" | open since 2026-05-12, labels bug and lib/std, no milestone | Fault 1, case A. Comments name 0.14.x, 0.15.x, 0.17.0-dev and, on 2026-11-24, the 0.17.1 release. One comment notes the missing `Proxy-Authorization` on CONNECT. |
| Pulls 36484 and 36737 (TLS for proxied connections) | not read: the pages returned HTTP 500 | Named in the issue and in search results as fixes in progress. Neither is in 0.18.0-dev.1452 (measured: the fault is there). |
| Issues 31305 and 31410, `ConnectTcpOptions.timeout` is ignored | open since 2026-02-22 and 2026-03-06, no milestone | Fault 2, the unread option. |
| Pull 31449, "wires up tcp connect timeout" | closed unmerged 2026-03-16 by the lead maintainer, whose only comment is a link to the code of conduct's "strict no-LLM / no-AI policy" | The reason is not stated on the page. |

Not found in issue 35294: the clear-text fallback of case B, and that the
`Authorization` header crosses the network in clear in both cases. The two
pull pages could not be read, so whether they cover it is unknown.

Address of the tracker: `https://codeberg.org/ziglang/zig` (`/issues/N`,
`/pulls/N`).

Consequence for a later report: Zig does not accept contributions written
with an LLM. This document and its scripts were written by one. If the
case-B finding is reported one day, a person writes the report in their own
words and checks the reproduction by hand; the facts above are the material,
not the text.

## What was not checked

- Windows and macOS (the code paths are shared; not run).
- A proxy given as `https://` (TLS to the proxy itself).
- `HTTP_PROXY` for plain http works (spike, test 1g); `all_proxy` not run.
- Whether a newer master than 0.18.0-dev.1452 has either fix.
