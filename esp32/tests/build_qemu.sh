#!/bin/sh
# Builds the firmware for QEMU, with a pretend dial pad: one normal copy, and one that crashes, to test going back.
# Run ESP-IDF's export.sh first.
set -e
cd "$(dirname "$0")/.."
certificates=build-qemu/test-certificates
if [ ! -f $certificates/ca.pem ]; then
    # A certificate authority for the tests only, so real https can be tried against this computer (10.0.2.2, from inside QEMU)
    mkdir -p $certificates build-qemu/test-keys
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=Softkey tests" -keyout build-qemu/test-keys/ca.key -out $certificates/ca.pem 2>/dev/null
    openssl req -newkey rsa:2048 -nodes -subj "/CN=10.0.2.2" -keyout build-qemu/test-keys/server.key -out build-qemu/test-keys/server.csr 2>/dev/null
    printf 'subjectAltName=IP:10.0.2.2,DNS:10.0.2.2\n' > build-qemu/test-keys/extra
    openssl x509 -req -in build-qemu/test-keys/server.csr -CA $certificates/ca.pem -CAkey build-qemu/test-keys/ca.key -CAcreateserial \
        -days 3650 -extfile build-qemu/test-keys/extra -out build-qemu/test-keys/server.pem 2>/dev/null
    rm -f $certificates/*.srl
fi
idf.py -B build-qemu -DSDKCONFIG=build-qemu/sdkconfig -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.qemu" build
(cd build-qemu && python -m esptool --chip esp32s3 merge_bin --fill-flash-size 16MB -o flash.bin @flash_args)
if [ "$1" = all ]; then
    echo 'CONFIG_SOFTKEY_BROKEN=y' > build-qemu/broken.defaults
    idf.py -B build-qemu/broken -DSDKCONFIG=build-qemu/broken-sdkconfig -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.qemu;build-qemu/broken.defaults" build
fi
