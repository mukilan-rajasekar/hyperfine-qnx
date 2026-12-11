#!/usr/bin/env bash
# Install QNX SDP 8.0 headless with the QNX Software Center CLI (Linux host / Codespace).
# Needs a myQNX account with the free non-commercial SDP 8.0 license deployed to it.
# The password is read from the terminal (not echoed) and only lives in this process.
set -euo pipefail
QSC_INSTALLER="${QSC_INSTALLER:-$HOME/qnx-setup.run}"   # qnx-setup-2.0.4-*-linux.run from qnx.com (login required)
QSC_DIR="${QSC_DIR:-$HOME/qnx/qsc}"
SDP_DIR="${SDP_DIR:-$HOME/qnx800}"
if [ ! -x "$QSC_DIR/qnxsoftwarecenter/qnxsoftwarecenter_clt" ]; then
  "$QSC_INSTALLER" force-override disable-auto-start agree-to-license-terms "$QSC_DIR"
fi
CLT="$QSC_DIR/qnxsoftwarecenter/qnxsoftwarecenter_clt"
QNX_USER="${QNX_USER:-}"
[ -n "$QNX_USER" ] || read -rp "myQNX email: " QNX_USER
read -rsp "myQNX password (not shown): " QNX_PW; echo
"$CLT" -myqnx.user "$QNX_USER" -myqnx.password "$QNX_PW" -syncLicenseKeys
"$CLT" -myqnx.user "$QNX_USER" -myqnx.password "$QNX_PW" -installBaseline com.qnx.qnx800 -destination "$SDP_DIR" -cleanInstall
# QEMU quick-start target image (optional, for mkqnximage-free booting)
"$CLT" -myqnx.user "$QNX_USER" -myqnx.password "$QNX_PW" -destination "$SDP_DIR" -installPackage com.qnx.qnx800.quickstart.qemu || echo "quickstart.qemu package not installed (optional)"
unset QNX_PW
ls "$SDP_DIR"/qnxsdp-env.sh && echo "SDP installed. Next: source $SDP_DIR/qnxsdp-env.sh && ./scripts/build-qnx.sh"
