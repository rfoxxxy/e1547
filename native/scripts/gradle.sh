#!/bin/bash
set -euo pipefail
native_root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -n "${E1547_JAVA_HOME:-}" ]]; then
  export JAVA_HOME="$E1547_JAVA_HOME"
elif [[ -z "${JAVA_HOME:-}" ]] && [[ -x /usr/libexec/java_home ]]; then
  JAVA_HOME="$(/usr/libexec/java_home -v 27 2>/dev/null || true)"
  export JAVA_HOME
fi
if [[ -z "${JAVA_HOME:-}" || ! -x "$JAVA_HOME/bin/java" ]]; then
  echo 'Set E1547_JAVA_HOME or JAVA_HOME to JDK 27.' >&2
  exit 1
fi
java_major="$("$JAVA_HOME/bin/java" -XshowSettings:properties -version 2>&1 | awk '/java.specification.version =/ {print $3}')"
if [[ "$java_major" != "27" ]]; then
  echo "This native toolchain uses JDK 27; selected Java is $java_major." >&2
  exit 1
fi
export PATH="$JAVA_HOME/bin:$PATH"
cd "$native_root"
exec ./gradlew "$@"
