#!/usr/bin/env bash
# Mesure l'autoscaling pendant un run Locust : un échantillon toutes les 10 s dans un CSV.
# Usage : ./serving/measure_m5.sh <users> <spawn-rate> <durée>   (ex. 100 20 2m)
set -u
USERS=$1; RATE=$2; DUR=$3
NS=scoring
REV=$(kubectl get isvc scoring-model -n $NS -o jsonpath='{.status.components.predictor.latestReadyRevision}')
SEL="serving.knative.dev/revision=$REV"
OUT=reports/m5/scale_run_${USERS}.csv
echo "t_s,pods_running,cpu_total_m,mem_total_mi" > "$OUT"
T0=$(date +%s)
( while true; do
    P=$(kubectl get pods -n $NS -l $SEL --no-headers 2>/dev/null | grep -c Running)
    TOP=$(kubectl top pods -n $NS -l $SEL --no-headers 2>/dev/null)
    CPU=$(echo "$TOP" | awk '{gsub("m","",$2); s+=$2} END{print s+0}')
    MEM=$(echo "$TOP" | awk '{gsub("Mi","",$3); s+=$3} END{print s+0}')
    echo "$(( $(date +%s) - T0 )),$P,$CPU,$MEM" >> "$OUT"
    sleep 10
  done ) &
SAMPLER=$!
ISVC_HOST=${ISVC_HOST:-scoring-model-predictor.scoring.example.com} API_FORMAT=v1 \
uv run locust -f serving/locustfile.py --host http://localhost:30080 \
    --users "$USERS" --spawn-rate "$RATE" --run-time "$DUR" --headless --only-summary \
    --csv=reports/m5/run_${USERS}
kill $SAMPLER
