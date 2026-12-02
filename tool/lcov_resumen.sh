#!/usr/bin/env bash
# Resume coverage/lcov.info por archivo de servicio (líneas cubiertas / totales).
# Uso: bash tool/lcov_resumen.sh [coverage/lcov.info]
f="${1:-coverage/lcov.info}"
awk -F'[:,]' '
  /^SF:/   { file=substr($0,4); gsub(/\\/,"/",file) }
  /^LF:/   { lf=$2 }
  /^LH:/   { lh=$2 }
  /^end_of_record/ {
    if (file ~ /services\//) {
      n=file; sub(/.*\//,"",n);
      printf "%-28s %4d / %4d  %6.2f %%\n", n, lh, lf, (lf? 100*lh/lf : 0);
      tlh+=lh; tlf+=lf
    }
    alh+=lh; alf+=lf
  }
  END {
    printf "%-28s %4d / %4d  %6.2f %%\n", "TOTAL servicios", tlh, tlf, 100*tlh/tlf;
    printf "%-28s %4d / %4d  %6.2f %%\n", "TOTAL lib/ (todo)", alh, alf, 100*alh/alf;
  }' "$f" | sort
