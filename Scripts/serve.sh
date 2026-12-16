#!/bin/bash
# Serves the landing page and short links, and writes demo QR codes to qr-codes/.
# Usage: Scripts/serve.sh [port]
set -euo pipefail
cd "$(dirname "$0")/.."
PORT="${1:-8000}"
IP="$(ipconfig getifaddr en0 || ipconfig getifaddr en1 || echo localhost)"
TS="$(date +%s)"
QUERY="src=poster&cmp=launch-demo&med=print&ref=store-042&ts=$TS&city=Gurugram"
mkdir -p qr-codes

# Phone (iPhone Camera app or in-app scanner): landing page on the Mac's Wi-Fi address.
swift Scripts/make_qr.swift "http://$IP:$PORT/?$QUERY" qr-codes/phone-landing.png
# Simulator: same page on localhost (Safari there can't reach the LAN address reliably).
swift Scripts/make_qr.swift "http://localhost:$PORT/?$QUERY" qr-codes/simulator-landing.png
# Direct app link: opens the app only if it is installed.
swift Scripts/make_qr.swift "qrdemo://open?$QUERY" qr-codes/direct-app-link.png
# Short links: the QR holds only an ID; the data lives in Server/links.json.
swift Scripts/make_qr.swift "http://$IP:$PORT/qr/poster-042" qr-codes/phone-short-link.png
swift Scripts/make_qr.swift "http://localhost:$PORT/qr/poster-042" qr-codes/simulator-short-link.png

echo "Landing page (phone):     http://$IP:$PORT/?$QUERY"
echo "Landing page (simulator): http://localhost:$PORT/?$QUERY"
echo "Short link (phone):       http://$IP:$PORT/qr/poster-042"
echo "QR codes in qr-codes/. Phone and Mac must be on the same Wi-Fi."
exec python3 Scripts/server.py "$PORT"
