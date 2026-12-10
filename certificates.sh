#!/bin/bash
# Runs only in a short-lived, network-disabled helper container.
set -euo pipefail
umask 077
cd /work
P=/work/keystore_password
T=$(mktemp -d /tmp/wls-pki.XXXXXX); trap 'rm -rf "$T"' EXIT
kt() { keytool "$@"; }
case "${1:?operation required}" in
  ca)
    if [[ -e ca.p12 || -e ca.pem || -e trust.p12 ]]; then
      [[ -s ca.p12 && -s ca.pem && -s trust.p12 ]] || { echo 'Incomplete CA files; recover them manually'; exit 1; }
      exit 0
    fi
    kt -genkeypair -alias ca -keyalg RSA -keysize 3072 -sigalg SHA256withRSA -validity 1825 \
      -dname "CN=WebLogic Private CA $2" -ext bc:c -ext ku:c=keyCertSign,cRLSign \
      -keystore "$T/ca.p12" -storetype PKCS12 -storepass:file "$P" -keypass:file "$P"
    kt -exportcert -rfc -alias ca -keystore "$T/ca.p12" -storepass:file "$P" > "$T/ca.pem"
    kt -importcert -noprompt -alias ca -file "$T/ca.pem" -keystore "$T/trust.p12" -storetype PKCS12 -storepass:file "$P"
    install -m 600 "$T/ca.p12" ca.p12; install -m 600 "$T/trust.p12" trust.p12; install -m 600 "$T/ca.pem" ca.pem
    ;;
  leaf)
    name=$2; host=$3; san=$4; target="identity-$name.p12"
    [[ ! -e "$target" ]] || exit 0
    [[ -s ca.p12 && -s ca.pem && -s trust.p12 ]] || { echo 'Private CA missing'; exit 1; }
    kt -genkeypair -alias wls-identity -keyalg RSA -keysize 3072 -sigalg SHA256withRSA -validity 365 \
      -dname "CN=$host" -keystore "$T/leaf.p12" -storetype PKCS12 -storepass:file "$P" -keypass:file "$P"
    kt -certreq -alias wls-identity -keystore "$T/leaf.p12" -storepass:file "$P" -file "$T/request.csr"
    kt -gencert -alias ca -keystore ca.p12 -storepass:file "$P" -infile "$T/request.csr" -outfile "$T/leaf.pem" -rfc -validity 365 \
      -ext "SAN=$san" -ext ku:c=digitalSignature,keyEncipherment -ext eku=serverAuth,clientAuth
    kt -importcert -noprompt -alias ca -file ca.pem -keystore "$T/leaf.p12" -storepass:file "$P"
    kt -importcert -noprompt -alias wls-identity -file "$T/leaf.pem" -keystore "$T/leaf.p12" -storepass:file "$P"
    install -m 600 "$T/leaf.p12" "$target"
    ;;
  verify)
    name=$2; target="identity-$name.p12"
    kt -list -keystore trust.p12 -storetype PKCS12 -storepass:file "$P" >/dev/null
    kt -list -v -alias wls-identity -keystore "$target" -storetype PKCS12 -storepass:file "$P" > "$T/details"
    grep -q 'PrivateKeyEntry' "$T/details" || { echo 'wls-identity is not a private-key entry'; exit 1; }
    kt -exportcert -rfc -alias wls-identity -keystore "$target" -storepass:file "$P"
    ;;
  *) echo 'Invalid certificate operation'; exit 1;;
esac
