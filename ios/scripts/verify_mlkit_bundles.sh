#!/usr/bin/env bash
#
# Provenance and checksum verification for Google ML Kit Text Recognition Latin model bundle.
# Upstream source: https://github.com/d-date/google-mlkit-swiftpm/releases/tag/9.0.2
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
BUNDLE_DIR="${PROJECT_ROOT}/ios/Runner/LatinOCRResources.bundle"

echo "Verifying ML Kit LatinOCRResources.bundle integrity..."

if [ ! -d "${BUNDLE_DIR}" ]; then
  echo "ERROR: ${BUNDLE_DIR} does not exist!" >&2
  exit 1
fi

EXPECTED_CHECKSUMS=(
  "1a38b646d109c14dd8ae30d5f12a9036f60f9e923c9301337aa2507759f2b098  region_proposal_text_detector_tflite_gray_quantized.bincfg"
  "10f0cd4292d367b27782053dfc1860c0629b13098058b3ac1d6eca6288bbfb04  rpn_lstm_engine_tflite_latin.bincfg"
  "2906a3b00953351813c4917341e197107ed2aaac2d17650890758dc190271dee  rpn_text_detector_mobile_space_to_depth_quantized_v2.tflite"
  "7f931f6f7c1dd0ec591ace7780df91645a450fafc83505f3ff45ce5ef7c8441b  tflite_langid.tflite"
  "a050ebbb730708c8556a887793b87fce12ee9ffa517afc5205c71d4624bd7bc7  tflite_lstm_recognizer_latin_0.3.bincfg"
  "55150f2779d07936c9fbf8becbb8567fe3ea5ad6b6d944245829695a8ae968fa  tflite_lstm_recognizer_latin_0.3.class_lst"
  "64aba719b4ed1ee5b3d4886c5aaf0b1ac051bf5879e9b08e861e0e29e20a08a7  tflite_lstm_recognizer_latin_0.3.conv_model"
  "0ed62e4fbe0fc5c4090aec473b136e188f828590765c028382358daddb3ccb6e  tflite_lstm_recognizer_latin_0.3.lstm_model"
)

ALL_MATCHED=true

cd "${BUNDLE_DIR}"
for ENTRY in "${EXPECTED_CHECKSUMS[@]}"; do
  EXPECTED_HASH=$(echo "${ENTRY}" | awk '{print $1}')
  FILENAME=$(echo "${ENTRY}" | awk '{print $2}')

  if [ ! -f "${FILENAME}" ]; then
    echo "  [FAIL] Missing file: ${FILENAME}"
    ALL_MATCHED=false
    continue
  fi

  ACTUAL_HASH=$(shasum -a 256 "${FILENAME}" | awk '{print $1}')
  if [ "${EXPECTED_HASH}" = "${ACTUAL_HASH}" ]; then
    echo "  [OK] ${FILENAME}"
  else
    echo "  [FAIL] Hash mismatch for ${FILENAME}: expected ${EXPECTED_HASH}, got ${ACTUAL_HASH}"
    ALL_MATCHED=false
  fi
done

if [ "${ALL_MATCHED}" = true ]; then
  echo "All 8 ML Kit model assets verified successfully."
  exit 0
else
  echo "Verification failed." >&2
  exit 1
fi
