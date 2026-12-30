#!/bin/sh
# Wrapper installed as /usr/bin/fusermount3 (real binary diverted to fusermount3.distrib).
# Only when FUSE_ALLOW_OTHER=true: append allow_other to the "-o" option string so
# other UIDs (other containers/host) may access the mount the official app created.
# Everything else passes straight through to the real setuid helper.
REAL=/usr/bin/fusermount3.distrib
if [ "${FUSE_ALLOW_OTHER:-false}" = "true" ]; then
  out=""; prev=""; done_opt=0
  for a in "$@"; do
    if [ "$prev" = "-o" ] && [ "$done_opt" = "0" ]; then
      case ",$a," in *,allow_other,*) ;; *) a="$a,allow_other" ;; esac
      done_opt=1
    fi
    out="$out '$(printf %s "$a" | sed "s/'/'\\\\''/g")'"
    prev="$a"
  done
  # Unmount calls (-u/-z) carry no -o; they pass through untouched below.
  case " $* " in
    *" -u "*|*" -uz "*|*" -z "*) exec "$REAL" "$@" ;;
  esac
  eval "exec \"\$REAL\" $out"
fi
exec "$REAL" "$@"
