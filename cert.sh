#!/bin/bash
set -euo pipefail
umask 077
cd /work/secrets
P=$(tr -d '\r\n' < keystore_password)
if [ ! -f trust.p12 ]; then
  [ -f ca.p12 ] || keytool -genkeypair -alias ca -keyalg RSA -keysize 2048 -validity 1825 -dname "CN=WebLogic TEST CA $DOMAIN_NAME" -ext bc:c -ext ku:c=keyCertSign,cRLSign -keystore ca.p12 -storetype PKCS12 -storepass "$P" -keypass "$P"
  keytool -exportcert -rfc -alias ca -keystore ca.p12 -storepass "$P" > /tmp/ca.pem
  keytool -J-Dkeystore.pkcs12.certProtectionAlgorithm=NONE -J-Dkeystore.pkcs12.macAlgorithm=NONE -importcert -noprompt -alias ca -file /tmp/ca.pem -keystore trust.p12 -storetype PKCS12 -storepass "$P"
fi
if [ ! -f "identity-$ROLE.p12" ]; then
  [ -f ca.p12 ] || { echo "Provide CA-issued identity-$ROLE.p12"; exit 1; }
  S="dns:$CERT_HOST,dns:localhost,ip:127.0.0.1"
  [ "$MODE" != single ] || S="$S,dns:$CERT_HOST.$DOMAIN_NAME-net"
  keytool -exportcert -rfc -alias ca -keystore ca.p12 -storepass "$P" > /tmp/ca.pem
  keytool -genkeypair -alias wls-identity -keyalg RSA -keysize 2048 -validity 825 -dname "CN=$CERT_HOST" -keystore "identity-$ROLE.p12" -storetype PKCS12 -storepass "$P" -keypass "$P"
  keytool -certreq -alias wls-identity -keystore "identity-$ROLE.p12" -storepass "$P" -file /tmp/req
  keytool -gencert -alias ca -keystore ca.p12 -storepass "$P" -infile /tmp/req -outfile /tmp/crt -rfc -validity 825 -ext "SAN=$S" -ext ku:c=digitalSignature,keyEncipherment -ext eku=serverAuth,clientAuth
  keytool -importcert -noprompt -alias ca -file /tmp/ca.pem -keystore "identity-$ROLE.p12" -storepass "$P"
  keytool -importcert -noprompt -alias wls-identity -file /tmp/crt -keystore "identity-$ROLE.p12" -storepass "$P"
fi
# Container Oracle user needs read access; parent directory is private on host.
chmod 644 admin.properties keystore_password trust.p12 app.env "identity-$ROLE.p12"
