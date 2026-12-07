#!/bin/bash
# Shim-free reproductions of the std.http faults, zig 0.17.1 and 0.18.0-dev.1452. Local only.
set -u
S=$HOME/rz/zstdhttp; cd "$S"; export TMPDIR=$S/tmp; mkdir -p tmp
Z17=$HOME/rz/wt/just-works/.pixi/envs/default/bin/zig; ZM=$HOME/rz/zig-0.18.0-dev.1452/zig
el() { awk "BEGIN{printf \"%.1f\", $(date +%s.%N) - $1}"; }
pids=""
for m in accept:28921 refuse:28922 mute:28923 full:28924; do
  python3 -I "$S/sniff.py" ${m%:*} ${m#*:} "$S/sniff-${m%:*}.log" > /dev/null 2>&1 < /dev/null & pids="$pids $!"
done
sleep 1
for n in 17 m; do
  if [ $n = 17 ]; then Z=$Z17; else Z=$ZM; fi
  export ZIG_GLOBAL_CACHE_DIR=$S/zg$n ZIG_LOCAL_CACHE_DIR=$S/zl$n
  echo "######## zig $($Z version)"
  "$Z" build-exe repro.zig -OReleaseSafe -femit-bin=repro-$n 2>&1 | tail -5; ls -l repro-$n | awk '{print "built repro-'$n'", $5, "bytes"}'
  for mode in accept refuse; do
    p=28921; [ $mode = refuse ] && p=28922
    : > sniff-$mode.log
    echo "== 1/2. https URL, https_proxy = a proxy that answers CONNECT with $([ $mode = accept ] && echo 200 || echo 407)"
    https_proxy=http://127.0.0.1:$p timeout 30 ./repro-$n "https://target.invalid/private?query=1"; echo "rc=$?"
    echo "-- the proxy's log:"; cat sniff-$mode.log
  done
  : > sniff-accept.log
  echo "== 1b. zig fetch itself, https_proxy = the accepting proxy"
  https_proxy=http://127.0.0.1:28921 timeout 150 "$Z" fetch "https://target.invalid/x.tar.gz" 2>&1 | tail -2 | cut -c1-200; echo "rc=${PIPESTATUS[0]}"
  echo "-- the proxy's log:"; cat sniff-accept.log
  echo "== 3. https to a server that accepts and never answers (TLS handshake), no proxy, limit 45 s"
  s=$(date +%s.%N); timeout 45 ./repro-$n "https://127.0.0.1:28923/"; echo "rc=$? after $(el $s) s (124 = still waiting when killed)"
  echo "== 4. http to a port whose connect gets no answer, no proxy, limit 300 s"
  s=$(date +%s.%N); timeout 300 ./repro-$n "http://127.0.0.1:28924/"; echo "rc=$? after $(el $s) s"
done
echo "== for comparison, curl $(curl --version | head -1 | cut -d' ' -f2) with --connect-timeout 5 on cases 3 and 4"
s=$(date +%s.%N); curl -sS --connect-timeout 5 -o /dev/null https://127.0.0.1:28923/ 2>&1 | cut -c1-120; echo "after $(el $s) s"
s=$(date +%s.%N); curl -sS --connect-timeout 5 -o /dev/null http://127.0.0.1:28924/ 2>&1 | cut -c1-120; echo "after $(el $s) s"
kill $pids 2>/dev/null
echo REPRO-DONE
