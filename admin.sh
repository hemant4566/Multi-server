#!/bin/bash
source /opt/wls-platform/common.sh
prepare_boot
if [[ ! -f "$D/config/config.xml" ]]; then
  echo "Creating secured WebLogic domain $DOMAIN_NAME"
  wlst.sh "$PLATFORM/create-domain.py"
  [[ -f "$D/config/config.xml" ]] || { echo 'Domain creation failed'; exit 1; }
fi
if [[ ! -s /export/managed-domain.jar ]]; then
  echo 'Packing encrypted managed-domain template'
  tmpdir=$(mktemp -d /export/.pack.XXXXXX)
  trap 'rm -rf "$tmpdir"' EXIT
  /u01/oracle/oracle_common/common/bin/pack.sh -managed=true -domain="$D" \
    -template="$tmpdir/managed-domain.jar" -template_name="$DOMAIN_NAME managed" -log=STDOUT -log_priority=WARNING
  chmod 640 "$tmpdir/managed-domain.jar"
  mv "$tmpdir/managed-domain.jar" /export/managed-domain.jar
  rmdir "$tmpdir"; trap - EXIT
fi
exec "$D/startWebLogic.sh"
