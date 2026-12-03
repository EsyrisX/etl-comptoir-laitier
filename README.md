# Le Comptoir Laitier : chaîne ETL des ventes

Charge dans PostgreSQL les ventes du Comptoir Laitier (une fromagerie en
ligne qui livre aussi 12 crémiers) à partir de 4 fichiers. Le but : répondre
aux 3 questions de la direction, c'est-à-dire ce qui a été vendu, à qui et
sur quelles références ; quel crémier décroche ; le CA par mois et par
canal. Tout se lance avec une seule commande.

L'analyse du besoin (ce qui est demandé, les fichiers, les difficultés, les
hypothèses) est dans `docs/analyse_du_besoin.txt`.

## Entrées

Dans `data/landing/`, 4 fichiers qu'on ne modifie jamais :

- `commandes_web.json` : 1 210 commandes de la boutique, avec leurs lignes
  dedans (octobre 2025 à janvier 2026) ;
- `livraisons_cremiers.csv` : 444 livraisons aux crémiers. Séparateur « ; »,
  windows-1252, dates en 4 formats, quantités du genre « 12 pc » ou « --3 »,
  prix avec virgule ou point ;
- `catalogue_produits.xml` : 16 produits ;
- `cremiers.csv` : 12 crémiers.

## Sorties

- `dim_produit` (clé `reference`) et `dim_cremier` (clé `code_cremier`) ;
- `fait_commande_web` (clé `numero_commande`) et `fait_commande_web_ligne`
  (clé `numero_commande` + `reference`) ;
- `fait_livraison` : `code_cremier`, `date_livraison`, `reference` et
  `quantite` sont uniques ensemble (`uk_livraison`) ;
- `journal_rejet` : les lignes écartées, avec le motif ;
- `journal_execution` : les compteurs et la durée de chaque exécution ;
- les vues `v_ca_mensuel` et `v_activite_cremier`, qui répondent à la
  direction ;
- `data/rejets/` : les doublons écartés et les rejets, en fichiers.

## Organisation du projet

```
data/
├── landing/     les 4 sources, jamais modifiées
├── staging/     intermédiaires, jetables
├── rejets/      lignes écartées, avec leur motif
└── entrepot/    fichiers livrés
pipelines/
├── referentiels/    01a produits, 01b crémiers
├── ventes/          02a et 02b commandes web, 03 livraisons
└── supervision/     04 journal d'exécution
workflows/       05_chaine_comptoir : la chaîne orchestrée
datasets/        jeux de données du test unitaire
infra/           base PostgreSQL (Docker) et scripts SQL
docs/            analyse du besoin, modèle d'environnement
```

Les chemins passent par des variables du projet : `INPUTS_DIR` (landing),
`STAGING_DIR`, `REJETS_DIR` et `OUTPUTS_DIR` (entrepot).

## Prérequis

- Apache Hop 2.19 et Java 17
- Docker Desktop
- Git

## Installation

1. Dans `infra/`, lancer `docker compose up -d`. Le conteneur `cl-postgres`
   crée tout seul la base `comptoir_laitier`, les tables et les vues
   (port 5434 sur la machine).
2. Copier `docs/env-dev.json.exemple` **en dehors du projet** sous le nom
   `env-dev.json`, et mettre les vraies valeurs (port 5434, base
   `comptoir_laitier`, utilisateur et mot de passe `hop`).
3. Dans Hop, ajouter le projet (son dossier), puis créer l'environnement
   `comptoir-laitier-dev` qui pointe vers ce fichier.
4. Tester la connexion `cl_postgres`, lancer la chaîne, et vérifier qu'on a
   bien 369 lignes dans `fait_livraison` :

        docker exec -it cl-postgres psql -U hop -d comptoir_laitier -c "SELECT count(*) FROM fait_livraison;"

Pour utiliser le conteneur du module à la place (`sge-postgres`, port 5433) :
créer la base `comptoir_laitier` avec `psql`, y passer les 2 scripts de
`infra/init/`, et mettre le port 5433 dans `env-dev.json`.

## Lancer la chaîne

Depuis le dossier d'installation de Hop, dans PowerShell :

    .\hop-run.bat -e comptoir-laitier-dev -r local -f '${PROJECT_HOME}/workflows/05_chaine_comptoir.hwf' -l BASIC

Code de sortie : 0 si tout va bien, 1 en cas d'échec (à lire dans
`$LASTEXITCODE`).

Pas de paramètre : les 4 fichiers couvrent une période fixe, rien ne change
d'un lancement à l'autre. Les apostrophes autour de `${PROJECT_HOME}` sont
obligatoires, sinon PowerShell remplace la variable avant que Hop la reçoive.

La chaîne vérifie que les 4 fichiers sont là et que la base répond, puis
lance dans l'ordre `01a`, `01b`, `02a`, `02b` et `03`. L'ordre vient des clés
étrangères : produits et crémiers d'abord, puis les commandes, puis les
livraisons. Si une condition manque ou si un pipeline plante, elle s'arrête
en échec, et le journal dit quel fichier manque ou quelle étape a échoué.

## Gestion des échecs

Ce qui interrompt la chaîne (trace `[Error]`, puis arrêt, code de sortie 1) :

- un des 4 fichiers est absent ;
- la base ne répond pas ;
- un pipeline échoue (par exemple une contrainte de la base violée).

Ce qui est seulement signalé, sans rien arrêter :

- les doublons, écrits dans `data/rejets/` ;
- les lignes qui ne se rapprochent pas, écrites dans
  `data/rejets/rejets_livraisons.csv` et dans `journal_rejet`.

La règle : une donnée mauvaise ne doit pas bloquer les bonnes, mais un
problème d'environnement ou de structure doit tout arrêter avant d'écrire.
Les vérifications passent avant les chargements, donc rien n'est modifié si
un fichier manque.

## Découpage et clés

- Un pipeline par table ou par source, pour pouvoir relancer et lire chacun
  seul : 01a et 01b pour les référentiels, 02a et 02b pour les commandes (une
  commande et ses lignes sont deux tables), 03 pour les livraisons.
- Clés : `reference`, `code_cremier` et `numero_commande` viennent des
  sources. Pour une ligne de commande, `numero_commande` + `reference`. Les
  livraisons n'ont pas d'identifiant : la clé est `code_cremier`,
  `date_livraison`, `reference` et `quantite`, qui sert aussi à retrouver les
  doublons.

## Décisions de traitement

- Chargement en *Insert / Update* sur la clé naturelle de chaque table : on
  peut relancer sans doublon ni erreur. Si ça plante au milieu, il suffit de
  relancer la chaîne.
- Les doublons exacts sont écartés vers `data/rejets/` au lieu d'être
  supprimés sans trace : 40 commandes, 101 lignes de commande, 75 livraisons.
- Livraisons, à clé égale : on garde la ligne qui a un prix saisi, puis la
  remise la plus faible. Sans ça, le résultat dépendrait de l'ordre du
  fichier. Un seul cas où les doublons n'ont pas la même remise (CRM-005,
  CHE-FRA, 5 janvier 2026).
- Prix absent (22 lignes) : recalculé avec le prix public et la remise, et
  marqué `prix_impute = 1`. Sur ce jeu, les 22 lignes sont des doublons de
  lignes qui ont leur prix, donc l'imputation est codée mais ne sert pas.
- Quantités négatives gardées : ce sont des retours (31 lignes chargées),
  pas des erreurs. Les supprimer ferait gonfler le CA.
- Le crémier est retrouvé grâce à une clé (minuscules, sans accents, sans
  espaces autour), parce que la même enseigne est écrite de plusieurs façons
  dans les livraisons.
- Département et code postal en texte : « 08 » ne doit pas devenir 8.
- Pour les commandes, une contrainte violée (quantité, référence inconnue)
  fait échouer le pipeline au lieu d'écarter la ligne. Le jeu est propre, et
  un échec bien visible vaut mieux qu'une perte en silence.

Le détail de chaque décision est dans les notes des canevas.

## Contrôles

- `fait_livraison` : 369 lignes. 444 lues = 369 chargées + 75 doublons +
  0 rejet.
- `journal_execution` : une ligne par transform et par exécution. Une
  relance ne met rien à jour (`lignes_u` à 0 sur les transforms de
  chargement).
- `journal_rejet` : vide sur ce jeu. `data/rejets/` contient les 3 fichiers
  de doublons.
- Prix : tous les prix chargés sont égaux au prix public du catalogue moins
  la remise (0 écart sur les livraisons et sur les lignes web) :

        docker exec -it cl-postgres psql -U hop -d comptoir_laitier -c "SELECT count(*) FROM fait_livraison l JOIN dim_produit p USING (reference) WHERE abs(l.prix_unitaire - round(p.prix_public * (1 - l.remise_pct / 100), 2)) > 0.011;"

  Le résultat attendu est 0.
- Test unitaire `test_normalisation_livraisons`, sur `ds_livraisons_test` :
  5 lignes brutes (4 formats de date, casse et espaces, « 12 pc », « --3 »,
  prix absent) donnent 5 lignes normalisées. À relancer dès qu'on touche à
  `normalisation_champs`.

## Mesure de performance

Durée de chaque pipeline, lue dans les traces de `hop-run` (« Pipeline
duration »). Première exécution sur des tables vides, puis relance sans rien
vider. Une seule exécution chacune, sur le même poste.

| Pipeline | Tables vides | Relance | Écart |
|---|---|---|---|
| 01a_referentiel_produits | 0,36 s | 0,34 s | -5 % |
| 01b_referentiel_cremiers | 0,62 s | 0,50 s | -19 % |
| 02a_commandes_web_entetes | 3,41 s | 2,18 s | -36 % |
| 02b_commandes_web_lignes | 8,33 s | 5,08 s | -39 % |
| 03_livraisons_cremiers | 2,10 s | 1,01 s | -52 % |
| Chaîne complète | 16,39 s | 10,64 s | -35 % |

`02b` est le plus long : il pèse la moitié de la durée à vide, parce qu'il
écrit 2 901 lignes. La relance va un tiers plus vite : plus rien n'est
inséré (`O=0`) ni mis à jour (`U=0`), il reste la lecture, le tri, le
dédoublonnage et la recherche de chaque clé. Elle ne crée aucun doublon. Le
volume est petit (moins de 3 000 lignes par pipeline), donc le nombre de
copies de `chargement_ligne_commande_web` n'a pas été testé : le gain serait
trop faible pour se voir à cette échelle.

## Vérification des chiffres attendus

Lignes par table (attendu : 16, 12, 1 170, 2 901, 369) :

    docker exec -it cl-postgres psql -U hop -d comptoir_laitier -c "SELECT 'dim_produit', count(*) FROM dim_produit UNION ALL SELECT 'dim_cremier', count(*) FROM dim_cremier UNION ALL SELECT 'fait_commande_web', count(*) FROM fait_commande_web UNION ALL SELECT 'fait_commande_web_ligne', count(*) FROM fait_commande_web_ligne UNION ALL SELECT 'fait_livraison', count(*) FROM fait_livraison;"

Total des livraisons (attendu : 69 427,62 €) :

    docker exec -it cl-postgres psql -U hop -d comptoir_laitier -c "SELECT sum(montant) FROM fait_livraison;"

CA web des commandes livrées (attendu : 91 177,30 €) :

    docker exec -it cl-postgres psql -U hop -d comptoir_laitier -c "SELECT sum(l.montant) FROM fait_commande_web_ligne l JOIN fait_commande_web c USING (numero_commande) WHERE c.statut = 'livree';"

CA web par mois (attendu : octobre 16 451,90 ; novembre 18 913,60 ;
décembre 42 254,60 ; janvier 13 557,20) :

    docker exec -it cl-postgres psql -U hop -d comptoir_laitier -c "SELECT mois, sum(ca_net) FROM v_ca_mensuel WHERE canal = 'web' GROUP BY 1 ORDER BY 1;"

CA crémiers par mois (attendu : 19 272,72 ; 21 721,98 ; 14 317,02 ;
14 115,90) :

    docker exec -it cl-postgres psql -U hop -d comptoir_laitier -c "SELECT mois, sum(ca_net) FROM v_ca_mensuel WHERE canal = 'cremier' GROUP BY 1 ORDER BY 1;"

Crémier qui décroche (attendu : Ferme Bertrand, 0 € en décembre et en
janvier) :

    docker exec -it cl-postgres psql -U hop -d comptoir_laitier -c "SELECT raison_sociale, mois, ca_net FROM v_activite_cremier WHERE ca_net = 0;"
