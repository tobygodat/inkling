#!/bin/bash
# Run the independent reader smoke test on the public demo simulator.
set -euo pipefail
exec blood/compare/app/reader-journeys.sh ReaderControls
