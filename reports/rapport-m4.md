# Lab 4 : packaging du modèle

**Binôme :** TODO · **Dataset :** german-credit · **Modèle :** scoring-model v1

## 1. Comparatif des tailles

| Image | Taille | CVE HIGH + CRITICAL |
|---|---|---|
| scoring-api:naive | 2,22 Go | 488 (HIGH 482, CRITICAL 6) |
| scoring-api:optimized | 535 Mo | 57 (HIGH 57, CRITICAL 0) |
| scoring-api:bentoml | 1,44 Go | 369 (HIGH 366, CRITICAL 3) |

## 2. Comparatif des latences

1000 appels par backend après 10 appels de chauffe, x86_64, Python 3.12.15.

| Backend | P50 (ms) | P95 (ms) | P99 (ms) |
|---|---|---|---|
| sklearn_pipeline | 8.381 | 10.187 | 11.093 |
| onnx_python | 0.265 | 0.365 | 0.424 |
| onnx_batch_100 | 0.618 | 1.064 | 1.355 |

Accélération ONNX vs scikit-learn (P50, 1 ligne) : x31,7.

## 3. Interprétation

**Pourquoi l'image optimisée est-elle plus petite ?** Elle part de `python:3.12-slim`, utilise un build multi-stage (les dépendances sont installées dans un stage « builder » puis copiées, sans cache pip ni outils de build) et n'embarque que ONNX Runtime, pandas, numpy et FastAPI. L'image naïve installe scikit-learn, SciPy, MLflow et copie tout le repo, avec le cache pip.

**Pourquoi ONNX est-il plus rapide que scikit-learn ?** ONNX Runtime exécute un graphe statique déjà optimisé, avec un moteur C++, alors que le pipeline scikit-learn passe par du code Python, pandas et plusieurs transformateurs à chaque appel. Sur une ligne : 0,265 ms contre 8,381 ms (x31,7). En lot de 100 lignes : 0,618 ms au total, soit environ 0,006 ms par ligne.

**Que montrent les scans Trivy et ModelScan ?** Trivy : le nombre de CVE suit la taille de l'image. L'image optimisée (57 HIGH, 0 CRITICAL) a une surface d'attaque bien plus faible que le Bento (369) et la naïve (488, dont 6 CRITICAL). ModelScan : le modèle ONNX est ignoré (« skipped »), il est sûr par construction (graphe protobuf déclaratif, sans code), pas parce qu'il a été analysé. Le modèle du Registry est au format skops : `get_untrusted_types` renvoie seulement `numpy.dtype`, un type inoffensif autorisé au Lab 1. Avec notre version de numpy, ModelScan n'a pas pu analyser les `.npy` du `.skops` (`_check_version` absent) : son « No issues found » n'est donc pas une garantie, la sécurité vient de skops et de sa liste de types autorisés.

Autres différences : le Bento renvoie 400 (et non 422) sur une requête invalide, et son modèle est un pickle (`saved_model.pkl`).

## 4. Choix recommandé

`scoring-api:optimized` : la plus petite des trois images, la plus rapide (ONNX Runtime), la moins vulnérable (0 CRITICAL), exécutée en utilisateur non-root avec `HEALTHCHECK`, et sans pickle (le modèle est un graphe ONNX). Le Bento reste pratique pour déployer vite avec scikit-learn, mais son image est près de trois fois plus lourde et son modèle est un pickle.

## 5. Pistes d'amélioration

- Quantization INT8 du modèle ONNX pour réduire la latence et la taille.
- Image distroless (ou `python:3.12-slim` épinglée par digest) pour réduire les CVE.
- Scanner avec Trivy dans la CI à chaque build.
- Rendre le scan ModelScan fiable (version de numpy compatible) et le lancer sur chaque modèle du Registry.
