# Benchmark de latence — german-credit, modèle v1

1000 appels par backend, après 10 appels de chauffe · x86_64 · Python 3.12.15

| Backend | P50 (ms) | P95 (ms) | P99 (ms) |
|---|---|---|---|
| sklearn_pipeline | 8.381 | 10.187 | 11.093 |
| onnx_python | 0.265 | 0.365 | 0.424 |
| onnx_batch_100 | 0.618 | 1.064 | 1.355 |

Accélération ONNX vs scikit-learn (P50, 1 ligne) : x31.7
