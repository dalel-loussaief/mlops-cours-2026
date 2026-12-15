# Rapport — Lab 5 : Serving avec KServe

**Binôme :** TODO  
**Dataset :** german-credit  
**Modèle :** scoring-model v1  
**Seuil de décision servi :** 0.3182

## 1. Résumé

L'InferenceService `scoring-model` (mode Knative) exécute l'image `localhost:5001/scoring-api` (FastAPI + ONNX Runtime) derrière la passerelle Kourier (NodePort 30080, routage par en-tête `Host`).

L'autoscaler Knative (KPA) est configuré sur la métrique `rps`, avec une cible de 200 requêtes/s par pod et une capacité configurée entre 1 et 5 pods.

La version 2.0.0 a été promue à 100 % du trafic après un déploiement canary 90/10.

L'environnement repose sur une VM disposant de 4 vCPU et de 7,8 Go de RAM. Cette VM héberge simultanément Kubernetes, les services de prédiction et le générateur de charge Locust. Cette mutualisation des ressources constitue une limite importante pour les tests de forte concurrence.

## 2. Benchmark de latence

Quatre scénarios de charge ont été exécutés avec Locust sur l'endpoint `POST /predict`.

| Run | Requêtes | RPS | P50 (ms) | P95 (ms) | P99 (ms) | Erreurs (%) |
|---|---:|---:|---:|---:|---:|---:|
| run_100 | 10 618 | 95.0 | 810 | 1 200 | 1 400 | 0.00 |
| run_200 | 11 586 | 100.0 | 1 700 | 2 300 | 3 000 | 0.02 |
| run_500 | 13 290* | 74.9 | 3 100 | 18 000 | 29 000 | 0.36 |
| run_1000 | 16 162 | 90.2 | 6 100 | 38 000 | 47 000 | 0.52 |

*Pour le scénario run_500, le tableau récapitulatif indique 13 290 requêtes, alors que le rapport détaillé Locust en indique 13 405. Le rapport détaillé affiche 48 erreurs (0,36 %). Cet écart doit être vérifié dans les fichiers de résultats.*

### Analyse des résultats

**Run 100 :**

Avec 100 utilisateurs simultanés, le service atteint 95 requêtes/s. La latence P95 est de 1,2 seconde et aucun échec n'est enregistré dans le tableau récapitulatif.

**Run 200 :**

Le débit atteint 100 requêtes/s, soit le meilleur résultat observé. La latence P95 reste à 2,3 secondes et le taux d'erreur est de 0,02 %.

**Run 500 :**

Le débit diminue à 74,9 requêtes/s et la latence P95 atteint 18 secondes. Le rapport Locust détaillé identifie 48 erreurs HTTP 502, correspondant à environ 0,36 % des requêtes.

**Run 1000 :**

Le service traite 16 162 requêtes avec un débit de 90,2 requêtes/s. Toutefois, la latence P95 atteint 38 secondes et la latence P99 atteint 47 secondes. Le rapport Locust recense 84 erreurs HTTP 502, soit 0,52 %.

### Point de saturation

Les résultats montrent que l'augmentation du nombre d'utilisateurs ne produit pas une augmentation proportionnelle du débit.

Le débit reste globalement compris entre 75 et 100 requêtes/s, tandis que les latences augmentent fortement à partir de 500 utilisateurs.

Cette évolution indique une dégradation des performances sous forte concurrence. Elle peut être liée aux limites CPU de la VM, à la concurrence entre les requêtes et aux délais de traitement du backend.

Les résultats ne permettent toutefois pas d'attribuer cette saturation exclusivement au modèle.

## 3. Scale-up observé et autoscaling

La configuration KPA utilise une cible de 200 requêtes/s par pod, avec un minimum de 1 et un maximum de 5 réplicas dans la configuration de référence.

| Run | Pods observés | CPU moyen par pod | Temps de scale-up |
|---|---|---|---|
| run_100 | Non mesuré | Non mesuré | Non mesuré |
| run_200 | 1 (observation précédente) | Non mesuré | Aucun scale-up observé |
| run_500 | Non mesuré pendant toute la durée | Non mesuré | Non mesuré |
| run_1000 | Non mesuré pendant toute la durée | Non mesuré | Non mesuré |

Lors du run 200, le débit total d'environ 100 requêtes/s reste inférieur à la cible de 200 requêtes/s par pod. L'autoscaler n'a donc pas de raison évidente de créer un deuxième pod sur la base de cette métrique.

Les mesures disponibles ne permettent pas de confirmer précisément le comportement du scale-up pendant les scénarios à 500 et 1000 utilisateurs.

### Scale-to-zero et démarrage à froid

Une configuration avec `minReplicas: 0` a été observée pendant les expérimentations.

Le KPA affichait alors `NoTraffic`, avec un nombre de réplicas souhaité et actif égal à zéro.

Une observation antérieure du démarrage à froid dans le run 100 indique une durée maximale de requête de 10 087 ms, contre une médiane de 670 ms.

Cette mesure constitue un indice du coût du démarrage à froid, mais elle ne représente pas une comparaison contrôlée entre `minReplicas: 0` et `minReplicas: 1`.

La configuration finale de référence conserve `minReplicas: 1`.

## 4. Analyse Canary

La répartition observée sur 200 requêtes est :

| Version | Requêtes | Pourcentage |
|---|---:|---:|
| 1.0.0 | 177 | 88,5 % |
| 2.0.0 | 23 | 11,5 % |

Cette répartition est cohérente avec une configuration canary de 90/10.

Pour 200 requêtes, la répartition théorique est de 180 requêtes pour la v1 et de 20 pour la v2. L'écart observé reste compatible avec une variation statistique normale.

La version 2.0.0 a ensuite été promue à 100 % du trafic avec `canaryTrafficPercent: 100`, sur la révision `00006` lors de cette étape.

La v2 diffère de la v1 uniquement par l'ajout de la route `/version`. Le modèle et les prédictions restent identiques. Les 200 requêtes observées n'ont présenté aucune erreur.

Cette validation reste limitée par la taille de l'échantillon. Une promotion en production nécessiterait une comparaison plus longue des taux d'erreur et des latences P95 par version.

## 5. Points d'amélioration

1. **Ajuster la cible de l'autoscaler :** envisager une réduction de `scaleTarget` de 200 à environ 50 requêtes/s par pod. Il faudrait comparer le nombre de pods et la latence P95 lors d'un nouveau run 200. Sur une VM limitée à 4 vCPU, l'ajout de pods ne garantit cependant pas une amélioration.

2. **Conserver `minReplicas: 1` :** le démarrage à froid peut entraîner un délai supérieur à 10 secondes. Une comparaison contrôlée entre les configurations zéro et un réplica permettrait de quantifier précisément cet impact.

3. **Augmenter les ressources CPU :** la VM dispose de 4 vCPU partagés. Une augmentation des ressources et une surveillance de `kubectl top pods` pendant les tests permettraient d'identifier les limites réelles de calcul.

4. **Améliorer le traitement par lots :** lorsque le client le permet, le regroupement des prédictions peut réduire le coût de traitement par requête.

5. **Améliorer la stabilité :** analyser les réponses HTTP 502 et les redémarrages de conteneurs à l'aide des événements Kubernetes, des logs et des états précédents des pods.

## 6. Comparatif des serveurs et bonus batch

Les tests comparatifs ont été réalisés avec 20 utilisateurs pendant une minute, avec une charge identique pour les deux serveurs.

| Serveur | Protocole | P50 (ms) | P95 (ms) | P99 (ms) | Débit (req/s) | Taille image | Mémoire pod |
|---|---|---:|---:|---:|---:|---:|---|
| FastAPI + ONNX Runtime (`scoring-model`) | V1 /predict | 57 | 220 | 350 | 70.7 | 535 Mo | Non mesuré |
| BentoML + scikit-learn (`scoring-bento`) | V1 /predict | 710 | 910 | 1 100 | 21.7 | 1,44 Go | Non mesuré |
| Triton + ONNX Runtime (`scoring-triton`) | V2 | Non réalisé | — | — | — | ≈ 15 Go | Non mesuré |

FastAPI présente un débit environ 3,3 fois supérieur à celui de BentoML et une latence médiane environ 12,5 fois plus faible.

Les deux serveurs produisent des prédictions identiques à une précision de 10⁻⁷ près, avec les probabilités observées suivantes : 0.50912535 et 0.26599582.

### Limitation du déploiement Triton

Triton n'a pas pu être déployé en raison de la taille de son image, estimée à environ 15 Go, alors que l'espace disque disponible sur la VM était d'environ 11 Go.

Le téléchargement a échoué avec `ImagePullBackOff`, après le délai de progression de Knative (`progressDeadline`).

L'InferenceService a été supprimé afin d'éviter de saturer davantage le disque.

### Bonus : traitement par lots

Avec `BATCH_SIZE=50`, le débit mesuré atteint 36,1 requêtes/s, soit environ :

36,1 × 50 = 1 805 prédictions/s.

En comparaison, le traitement unitaire atteint environ 70,5 prédictions/s sous la même charge de 20 utilisateurs.

Le traitement par lots permet donc d'atteindre environ 25,6 fois plus de prédictions par seconde dans cette expérimentation.

Il faut distinguer le débit de requêtes HTTP du débit de prédictions : une requête batch peut contenir plusieurs prédictions.

## 7. Stabilité et limites de l'environnement

L'environnement de test présente plusieurs contraintes :

- VM limitée à 4 vCPU et 7,8 Go de RAM.
- Ressources partagées entre Kubernetes, les serveurs et Locust.
- Plusieurs redémarrages de VM pendant les travaux.
- Erreurs HTTP 502 pendant les scénarios de forte charge.
- 12 redémarrages observés sur le pod BentoML lors d'un relevé.
- Ressources CPU et mémoire mesurées ponctuellement après les benchmarks, sans historique des pics.
- Absence de mesures complètes du nombre de pods et du temps de scale-up pendant chaque scénario.

Les mesures ponctuelles après le benchmark ont notamment affiché :

| Pod | CPU | Mémoire |
|---|---:|---:|
| scoring-bento | 10m | 367 Mi |
| scoring-model | 8m | 214 Mi |

Ces valeurs ne doivent pas être interprétées comme des moyennes ou des maxima pendant les tests.

## 8. Conclusion

Ce laboratoire a permis d'étudier le déploiement et l'évaluation d'un service de prédiction basé sur KServe, FastAPI et ONNX Runtime dans un environnement Kubernetes.

Les résultats montrent que le service atteint un débit maximal observé de 100 requêtes/s lors du scénario à 200 utilisateurs.

Au-delà de cette charge, les latences augmentent sensiblement et des erreurs HTTP 502 apparaissent. Le scénario à 1000 utilisateurs atteint une latence P95 de 38 secondes, ce qui souligne les limites de l'environnement sous forte concurrence.

L'expérimentation a également permis d'étudier les mécanismes de déploiement Canary, l'autoscaling Knative, le Scale-to-Zero, ainsi que les différences de performances entre FastAPI et BentoML.

Enfin, le test de traitement par lots montre un gain important de débit en termes de prédictions traitées par seconde.

Ces résultats mettent en évidence l'importance du dimensionnement des ressources, du choix du serveur d'inférence, de l'optimisation du traitement des requêtes et de la configuration de l'autoscaling pour construire une architecture MLOps performante et stable.
