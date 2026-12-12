#!/usr/bin/env bash
# Run in app/ after building the release APK, with the lift environment loaded.
set -euo pipefail
base="$GRADLE_USER_HOME/caches/modules-2/files-2.1"
classpath="build/app/tmp/kotlin-classes/release:$ANDROID_HOME/platforms/android-36/android.jar"
for j in "$base"/{com.rapid7.client/dcerpc/0.12.13,com.google.guava/{guava/33.4.8-android,failureaccess/*},commons-io/commons-io/2.19.0,org.apache.commons/commons-lang3/3.18.0,com.hierynomus/{smbj/0.14.0,asn-one/0.6.0},net.engio/mbassador/1.3.0,org.bouncycastle/bcprov-jdk18on/1.79,org.slf4j/slf4j-api/2.0.9,org.jetbrains.kotlin/kotlin-stdlib/2.4.0}/*/*.jar; do
  classpath="$classpath:$j"
done
# Optional read-only check of a known guest share on this workstation.
if [[ ${1:-} == --guest-only ]]; then
  exec java -cp "$classpath" tool/SmbSmoke.java --guest-only "${2:?expected share name}"
fi
export TEST_SECRET="$(openssl rand -hex 16)"
instance=$(docker run --pull=never --rm -d -p 127.0.0.1::445 --tmpfs /share:rw,mode=1777 dperson/samba \
    -u "misttest;$TEST_SECRET" -s "mist;/share;yes;no;no;misttest" \
    -s "public;/share;yes;yes;yes;all" -s 'private$;/share;yes;yes;no;misttest')
trap 'docker stop -t 2 "$instance" >/dev/null' EXIT
port=$(docker port "$instance" 445/tcp | cut -d: -f2)
sleep 3
java -cp "$classpath" tool/SmbSmoke.java "$port"
