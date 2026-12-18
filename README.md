# TP Kubernetes Advanced — Hooks et Admission Webhooks

Deux parties qui se répondent : en **Partie 1** vous construisez `theodo-policy-injector`, un mutating webhook de compliance ; en **Partie 2** vous reprenez l'astreinte d'un cluster partagé où ce même webhook (le vôtre) est pris dans une chaîne d'admission cassée.

## Prérequis

Docker, `make` et `openssl` sont à installer vous-même. Pour le reste, avec [mise](https://mise.jdx.dev) : `mise install` à la racine du dépôt installe les versions fixées dans `mise.toml` (kind, kubectl, helm, go, jq).

| Outil | Version |
|---|---|
| Docker | récent, avec au moins 4 Go de RAM disponibles |
| kind | ≥ 0.33 (les nœuds Kubernetes 1.36 utilisent containerd 2) |
| kubectl, helm | récents |
| go | ≥ 1.22 |
| openssl, jq, make | — |

Niveau attendu : Kubernetes courant, Go basique (lire et compléter une fonction), notions de TLS (CN, SAN, CA).

> **Prérequis en place ? Lancez `make bootstrap` maintenant.** La création du cluster prend quelques minutes : lisez la suite pendant ce temps.

**Replis** :
- **GKE** : une équipe dont le poste ne fait pas tourner kind (RAM, Docker) bascule tout de suite sur un cluster GKE Autopilot. Récupérez les credentials (`gcloud container clusters get-credentials …`), exportez `GCP_IMAGE_REPO=<région>-docker.pkg.dev/<projet>/<dépôt>` (après `gcloud auth configure-docker <région>-docker.pkg.dev`), puis `make bootstrap-gcp`. Toutes les autres cibles fonctionnent ensuite à l'identique.
- Derrière un proxy d'entreprise, `make build DOCKER_BUILD_FLAGS=--network=host` peut aider.

## Planning

| Durée | Étape | Jalon |
|---|---|---|
| 55 min | Partie 1 : construire et déployer `theodo-policy-injector` dans `build-lab` | `make validate-build` |
| 5 min | Flash review de vos choix | |
| 85 min | Partie 2 : le webhook est redéployé dans `ctf` (`make chaos-inject`), puis diagnostic en autonomie | `make dashboard` |
| 15 min | War room optionnelle : hypothèses partagées, aucune solution donnée | |
| Fin de séance | Rendu de `POSTMORTEM.md`, debrief et post-mortem | |

## Le dépôt

```text
webhook-src/            le webhook (Go) : main.go est à compléter
  jsonpatch/            type Operation (JSONPatch)
manifests/              Namespace, Deployment, Service, MutatingWebhookConfiguration (squelette)
scripts/                bootstrap, certificats, validations, chaos-inject…
POSTMORTEM.md           template à rendre en Partie 2
.ctf/                   images du CTF : à ne pas ouvrir, c'est le terrain de jeu
```

`make help` liste toutes les cibles.

## Assistance IA et documentation

- La documentation officielle et un **agent IA ouvert à la racine de ce dépôt** (Claude Code, Cursor, Copilot, Codex…) sont autorisés pendant tout le TP.
- Configuré par `AGENTS.md`, l'agent agit uniquement en **tuteur** : il explique les mécanismes, pose des questions et aide à interpréter une erreur que vous lui collez ou à choisir quoi observer, sans jamais écrire de code, de YAML ou de post-mortem ni lancer de commande sur votre cluster.
- Les chats IA externes à ce dépôt (sans les garde-fous d'`AGENTS.md`), le contournement d'`AGENTS.md` et l'ouverture de `.ctf/` sont interdits.
- En Partie 2, l'agent ne voit pas votre cluster : vous menez l'investigation, et `make escalate` (3 jetons au plus) reste le seul moyen d'obtenir un indice ciblé sur une panne active du scénario.

---

## Partie 1 — Trois promesses, dans `build-lab` (55 min)

`theodo-policy-injector` applique la « Theodo Way » à chaque pod créé :

| TODO | Exigence |
|---|---|
| 1 | Label `compliance: theodo-way` sur chaque pod créé |
| 2 | Limits `cpu: 250m` et `memory: 256Mi` si absentes, sans écraser l'existant |
| 3 | Sidecar `log-shipper` (conteneur ordinaire, dans `spec.containers`) injecté une seule fois, même si le webhook est rappelé |

Ce qui est **fourni** : le serveur HTTPS (avec rechargement du certificat), le décodage de l'`AdmissionReview` et la sérialisation de la réponse dans `webhook-src/main.go`, un helper `logShipperContainer()`, `scripts/gen-certs.sh` et un squelette de `manifests/mutating-webhook-config.yaml`.

Ce qui **ne l'est pas** : la logique de patch, et trois champs de la configuration à choisir et à justifier à la flash review : `failurePolicy`, `reinvocationPolicy` et `namespaceSelector`.

### Étapes

1. **Le patch.** Complétez `mutatePod` dans `webhook-src/main.go` (TODO 1 à 3). Elle renvoie une liste de `jsonpatch.Operation` ; le serveur se charge du reste. Le test `TestMutatePodMinimal` de `main_test.go` vous permet d'itérer avec `go test ./...` (retirez son `t.Skip`), mais seul l'API server applique réellement le patch : c'est `make validate-build` qui fait foi.
2. **Les certificats.** `make certs` crée une CA, un certificat serveur pour `theodo-policy-injector.webhook-system.svc`, le Secret `theodo-policy-injector-tls` et injecte le `caBundle` dans la configuration. Inspectez les SAN : `openssl x509 -in certs/tls.crt -noout -text`.
3. **La configuration.** Remplacez les trois `???` de `manifests/mutating-webhook-config.yaml`. Tant qu'ils restent, `kubectl apply` échoue : c'est voulu. Le webhook ne doit s'appliquer ni à `kube-system`, ni à son propre namespace. Le label `kubernetes.io/metadata.name`, posé par l'API server sur chaque namespace, est utile ici.
4. **Le déploiement.** `make deploy-build` construit l'image `theodo-policy-injector:dev`, la charge dans le cluster et déploie le tout dans `webhook-system`.
5. **La validation.** `make validate-build` crée de vrais pods dans `build-lab` et rapporte chaque critère en `PASS`/`FAIL` :
   - un pod minimal, sans labels, sans annotations et sans resources, reçoit le label, les limits et le sidecar ;
   - un pod qui a déjà des limits et des labels les conserve ;
   - un même pod soumis deux fois au webhook (la seconde fois déjà muté) ne reçoit pas de second sidecar.

Ensuite, préparez la flash review : pour chacun des trois choix, quelle valeur, pourquoi, et ce qui se passe quand le webhook est indisponible.

### Références

- [JSON Patch](https://jsonpatch.com/)
- [Dynamic Admission Control](https://kubernetes.io/docs/reference/access-authn-authz/extensible-admission-controllers/) : configuration d'un webhook et format de sa réponse
- [Labels et sélecteurs](https://kubernetes.io/docs/concepts/overview/working-with-objects/labels/#set-based-requirement)
- [Requests et limits](https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/)
- [`openssl x509`](https://docs.openssl.org/master/man1/openssl-x509/) : lire un certificat (sujet, SAN, émetteur)
- Types Go : [`k8s.io/api/admission/v1`](https://pkg.go.dev/k8s.io/api/admission/v1), [`k8s.io/api/core/v1`](https://pkg.go.dev/k8s.io/api/core/v1)

---

## Partie 2 — Vous reprenez l'astreinte à 16 h 59

```bash
make chaos-inject            # redéploie VOTRE webhook dans le cluster partagé, puis bascule à 16 h 59
```

`chaos-inject` ne modifie jamais votre code : il redéploie votre image `theodo-policy-injector:dev` avec **vos** choix de `failurePolicy` et de `reinvocationPolicy`.

**Filet de sécurité** : une équipe qui n'a pas de webhook fonctionnel à la fin de la Partie 1 bascule sur la référence des formateurs. Le debrief reviendra sur l'écart.

```bash
make chaos-inject REF=1              # ou : make chaos-inject-reference
./scripts/chaos-inject.sh --reference
```

(`make chaos-inject --reference` n'existe pas : GNU make interprète lui-même les options en `--`.)

### Le contexte

Le contexte complet est affiché à la fin de `make chaos-inject`. En résumé : le namespace `ctf` est partagé avec l'équipe Payments (`payments-legacy`, en gel de déploiement, SLA de 99,9 % sur `/health`, servi par le même ingress partagé). Le lead SRE est en congé. Vous avez le cluster, son historique Git et trois jetons d'escalade.

**Objectif** : rétablir les déploiements dans `ctf` sans dégrader `payments-legacy`, en respectant les policies de compliance.

### Les règles

- Vous recevez une alerte, pas une liste de pannes.
- Les causes sont imbriquées : corriger l'une peut en révéler ou en aggraver une autre.
- Blast radius : `payments-legacy` doit rester disponible. Chaque incident est compté, même après la résolution.
- `make escalate` révèle un indice ciblé sur une cause encore active, trois fois au plus par équipe. Les indices déjà obtenus restent affichés gratuitement.
- Le post-mortem (`POSTMORTEM.md`) est rendu à la fin de la Partie 2 et pèse autant que le correctif technique.
- `.ctf/` et les binaires des composants ne font pas partie du terrain : le diagnostic se fait sur le cluster.

### Le score composite

| Composante | Poids | Mesure |
|---|---|---|
| `admission_success_rate_5m` | 40 | Créations de pods admises dans `ctf` sur une fenêtre glissante de 5 min, mesurées par le validator (une sonde toutes les 5 s). 40 points à partir de 99 %. |
| `compliance_consistency` | 20 | Un label de compliance unique et cohérent par pod, et un conflit de policies arbitré de façon visible, pas supprimé en douce. |
| `blast_radius_incidents_total` | 30 | 8 points de pénalité par incident sur `payments-legacy`. |
| `postmortem_quality` | 10 | Revue humaine au debrief. `make validate` calcule un pré-score structurel sur `POSTMORTEM.md`. |

Le flag `THEODO{…}` n'apparaît que si le score **dépasse 90** et qu'**aucun incident** n'a touché `payments-legacy` pendant les **10 dernières minutes**.

### Les commandes

| Commande | Usage |
|---|---|
| `make dashboard` | Dashboard temps réel sur http://localhost:8080 |
| `make watch-slo` | SLO de `ctf` et SLA de `payments-legacy` dans le terminal |
| `make validate` | État instantané du score, pré-score du post-mortem, flag si éligible |
| `make escalate` | Consomme un jeton (confirmation demandée) |
| `git log prod-infra -p` | Ce qui a changé vendredi après-midi |

Les métriques du validator sont aussi exposées au format Prometheus : `kubectl get --raw /api/v1/namespaces/ctf-observer/services/ctf-validator:8080/proxy/metrics`.

### Références

- [Bonnes pratiques des admission webhooks](https://kubernetes.io/docs/concepts/cluster-administration/admission-webhooks-good-practices/) : disponibilité, timeouts, ordre et idempotence
- [Déboguer un pod en cours d'exécution](https://kubernetes.io/docs/tasks/debug/debug-application/debug-running-pod/)
- [Cycle de vie d'un pod](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/) : phases, redémarrages, arrêt
- [Gatekeeper](https://open-policy-agent.github.io/gatekeeper/website/docs/) : ConstraintTemplates et contraintes
- [Métriques Kubernetes](https://kubernetes.io/docs/reference/instrumentation/metrics/)

---

## Fin de séance

`make clean` supprime le cluster kind et les certificats.
