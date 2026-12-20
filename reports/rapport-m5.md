# Rapport — Lab 5 : serving avec KServe

**Binôme :** TODO · **Dataset :** german-credit · **Modèle :** scoring-model v1 · **Seuil de décision servi :** 0.3182

## 1. Résumé

L'InferenceService `scoring-model` (mode Knative) exécute l'image `localhost:5001/scoring-api` (FastAPI + ONNX Runtime) derrière la passerelle Kourier (NodePort 30080, routage par en-tête `Host`). L'autoscaler Knative (KPA) est configuré sur la métrique `rps` avec une cible de 200 requêtes/s par pod, entre 1 et 5 pods. En fin de lab, la version 2.0.0 reçoit 100 % du trafic après un canary 90/10. Le service tourne dans une VM de 4 vCPU qui héberge aussi le cluster et le générateur de charge : les chiffres sont donc plus bas que ceux d'un poste 8 cœurs.

## 2. Benchmark de latence

| Run | Requêtes | RPS | P50 (ms) | P95 (ms) | P99 (ms) | Erreurs (%) |
|---|---|---|---|---|---|---|
| run_100 | 12602 | 106.6 | 670 | 920 | 1100 | 0.00 |
| run_200 | 11586 | 100.0 | 1700 | 2300 | 3000 | 0.02 |
| run_500 | non exploitable | | | | | |
| run_1000 | non réalisé | | | | | |

Le run à 500 utilisateurs a fait s'effondrer la VM (100 % d'erreurs : passerelle et API Kubernetes saturées, redémarrages de Knative et de Kourier). Les fichiers sont conservés dans `reports/m5/vm_crash_500/` comme preuve. Un run à 200 utilisateurs l'a remplacé, et le run à 1000 n'a pas été tenté.

**Point de saturation :** le débit plafonne vers 100 requêtes/s dès 100 utilisateurs (106.6 req/s à 100 utilisateurs, 100.0 à 200). La latence suit la loi de Little : 100 utilisateurs / 106 req/s ≈ 0,9 s, 200 utilisateurs / 100 req/s ≈ 2 s, ce qui correspond au P50 observé plus le temps d'attente de Locust. Ajouter des utilisateurs ne fait donc qu'allonger les files d'attente. Ce plafond reflète la VM (4 vCPU partagés), pas le modèle.

## 3. Scale-up observé

| Run | Pods (max observé) | CPU moyen par pod | Temps pour atteindre ce nombre de pods |
|---|---|---|---|
| run_100 | non mesuré | non mesuré | non mesuré |
| run_200 | 1 (pas de scale-up) | non mesuré | sans objet |

Pas de scale-up au run 200 : le débit total (≈ 100 req/s) reste sous la cible de 200 req/s par pod, l'autoscaler n'a donc aucune raison de créer un pod. Le relevé du nombre de pods pendant ce run est lacunaire (la VM s'est figée plusieurs minutes), il n'est pas exploitable au-delà de ce constat.

**Scale-to-zero et démarrage à froid :** non mesurés dans la version finale (`minReplicas: 1`). Une trace du démarrage à froid existe dans le run 100 (service à zéro pod au départ) : le temps maximum d'une requête y est de 10,1 s, contre 0,67 s de médiane.

## 4. Analyse canary

Répartition observée sur 200 requêtes : 177 × 1.0.0 / 23 × 2.0.0.

Le split est cohérent avec 90/10 : l'attendu est 180 / 20, l'écart est de 3 requêtes, pour un écart-type théorique de √(200 × 0,1 × 0,9) ≈ 4,2. Avec 200 requêtes seulement, une variation de ± 8 requêtes est normale, il ne faut pas conclure à un défaut du routage sur quelques unités d'écart.

Décision : promotion de la v2.0.0 à 100 % (`canaryTrafficPercent: 100`, révision `00006`). La v2 diffère de la v1 uniquement par la route `/version` : même modèle, mêmes prédictions, aucune erreur dans les 200 requêtes. Cette décision repose sur peu de preuves. Avant une vraie promotion, il faudrait comparer le taux d'erreur et la latence P95 par version, sur une durée plus longue.

## 5. Points d'amélioration

1. **Baisser la cible de l'autoscaler** (`scaleTarget` de 200 à environ 50 req/s par pod) : à 100 req/s, l'autoscaler n'a jamais créé de pod. Mesure qui prouverait le gain : au même run 200 utilisateurs, nombre de pods supérieur à 1 et P95 réduit d'au moins 25 %. Réserve : sur 4 vCPU partagés, de nouveaux pods peuvent ne rien apporter si le CPU de la VM est le facteur limitant.
2. **Garder `minReplicas: 1`** : le démarrage à froid coûte plus de 10 s à la première requête (max 10 087 ms au run 100). Mesure : `curl -w "%{time_total}"` après un temps d'inactivité, avec `minReplicas: 0` puis `1`.
3. **Donner plus de CPU au pod et à la VM** : la limite est de 1 CPU par pod, et le run 500 a saturé la VM. Mesure : `kubectl top pods` pendant le run, puis comparaison du RPS maximal avant l'effondrement.
4. **Regrouper les demandes en lot** quand le client le permet (voir section 6) : le gain de débit est un facteur 25.

## 6. Comparatif des serveurs et bonus batch

20 utilisateurs, 1 minute, même charge pour les deux serveurs.

| Serveur | Protocole | P50 (ms) | P95 (ms) | P99 (ms) | Débit (req/s) | Image | Mémoire du pod |
|---|---|---|---|---|---|---|---|
| FastAPI + ONNX Runtime (scoring-model) | V1 /predict | 57 | 220 | 350 | 70.7 | 535 Mo | non mesuré |
| BentoML + scikit-learn (scoring-bento) | V1 /predict | 710 | 910 | 1100 | 21.7 | 1,44 Go | non mesuré |
| Triton + ONNX Runtime (scoring-triton) | V2 | non réalisé | | | | ≈ 15 Go sur disque | |

FastAPI est environ 3 fois plus rapide en débit et 12 fois en latence médiane que BentoML, qui embarque le pipeline scikit-learn complet. Les deux réponses sont identiques à 10⁻⁷ près (probabilités 0.50912535 / 0.26599582).

**Triton n'a pas pu être déployé** : son image fait environ 15 Go sur disque pour 11 Go disponibles dans la VM. Le téléchargement a échoué avec `ImagePullBackOff` après le délai de 10 minutes de Knative (`progressDeadline`), et l'InferenceService a été supprimé pour ne pas saturer le disque.

**Bonus batch (BATCH_SIZE=50) :** 36,1 requêtes/s × 50 ≈ 1 806 prédictions/s, contre 70,5 en unitaire (même charge de 20 utilisateurs) : regrouper les demandes divise le coût par prédiction d'un facteur 25.
