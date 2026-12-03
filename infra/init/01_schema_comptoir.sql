-- Base cible du projet Le Comptoir Laitier
-- Execute au premier demarrage du conteneur (voir infra/docker-compose.yml)

CREATE TABLE dim_produit (
    reference          VARCHAR(12)  PRIMARY KEY,
    libelle            VARCHAR(80)  NOT NULL UNIQUE,
    origine            VARCHAR(40),
    lait               VARCHAR(20),
    affinage_semaines  INTEGER,                      -- NULL : non applicable (coffrets, frais)
    prix_public        NUMERIC(8,2) NOT NULL,
    taux_tva           NUMERIC(4,1) NOT NULL,
    date_chargement    TIMESTAMP    NOT NULL DEFAULT now()
);

CREATE TABLE dim_cremier (
    code_cremier       VARCHAR(10)  PRIMARY KEY,
    raison_sociale     VARCHAR(80)  NOT NULL,
    cle_rapprochement  VARCHAR(80)  NOT NULL UNIQUE,  -- nom en minuscules, sans accents, sans espaces de bord
    ville              VARCHAR(60),
    departement        VARCHAR(3),                    -- texte : '08' ne doit pas devenir 8
    date_entree        DATE,
    date_chargement    TIMESTAMP    NOT NULL DEFAULT now()
);

CREATE TABLE fait_commande_web (
    numero_commande    VARCHAR(20)  PRIMARY KEY,
    date_commande      DATE         NOT NULL,
    email_client       VARCHAR(120) NOT NULL,
    code_postal        VARCHAR(5),
    statut             VARCHAR(20)  NOT NULL CHECK (statut IN ('livree','annulee','retournee')),
    date_chargement    TIMESTAMP    NOT NULL DEFAULT now()
);

CREATE TABLE fait_commande_web_ligne (
    numero_commande    VARCHAR(20)  NOT NULL REFERENCES fait_commande_web (numero_commande),
    reference          VARCHAR(12)  NOT NULL REFERENCES dim_produit (reference),
    quantite           INTEGER      NOT NULL CHECK (quantite > 0),
    prix_unitaire      NUMERIC(8,2) NOT NULL,
    montant            NUMERIC(12,2) GENERATED ALWAYS AS (quantite * prix_unitaire) STORED,
    date_chargement    TIMESTAMP    NOT NULL DEFAULT now(),
    PRIMARY KEY (numero_commande, reference)
);

CREATE TABLE fait_livraison (
    id_livraison       BIGSERIAL    PRIMARY KEY,
    code_cremier       VARCHAR(10)  NOT NULL REFERENCES dim_cremier (code_cremier),
    date_livraison     DATE         NOT NULL,
    reference          VARCHAR(12)  NOT NULL REFERENCES dim_produit (reference),
    quantite           INTEGER      NOT NULL CHECK (quantite <> 0),   -- negatif : retour (avoir)
    prix_unitaire      NUMERIC(8,2) NOT NULL,                         -- prix pratique, remise deja appliquee
    remise_pct         NUMERIC(4,1) NOT NULL DEFAULT 0,
    prix_impute        SMALLINT     NOT NULL DEFAULT 0,               -- 1 : prix absent de la source, recalcule
    reference_source   VARCHAR(20),                                   -- reference telle qu'ecrite dans la source
    commentaire        VARCHAR(60),
    montant            NUMERIC(12,2) GENERATED ALWAYS AS (quantite * prix_unitaire) STORED,
    date_chargement    TIMESTAMP    NOT NULL DEFAULT now(),
    CONSTRAINT uk_livraison UNIQUE (code_cremier, date_livraison, reference, quantite)
);
CREATE INDEX idx_livraison_cremier_date ON fait_livraison (code_cremier, date_livraison);

CREATE TABLE journal_rejet (
    -- colonnes larges et sans contrainte metier : le journal doit accepter ce que la cible a refuse
    id_rejet           BIGSERIAL    PRIMARY KEY,
    date_rejet         TIMESTAMP    NOT NULL DEFAULT now(),
    pipeline           TEXT,
    source             TEXT,          -- livraisons_cremiers.csv, commandes_web.json...
    identifiant_ligne  TEXT,          -- date|cle du cremier|reference, ou numero de commande
    motif              TEXT,
    ligne_source       TEXT,          -- ligne de la source, pour la rejouer apres correction
    -- cle de rejouabilite : relancer un pipeline ne duplique pas ses rejets
    CONSTRAINT uk_rejet UNIQUE (pipeline, source, identifiant_ligne, motif)
);

CREATE TABLE journal_execution (
    -- alimentee par 04_journal_execution : une ligne par transform et par execution
    id_execution       BIGSERIAL    PRIMARY KEY,
    date_journal       TIMESTAMP    NOT NULL DEFAULT now(),
    pipeline           TEXT,
    statut             TEXT,
    debut              TIMESTAMP,
    fin                TIMESTAMP,
    transform          TEXT,
    lignes_i           BIGINT,
    lignes_o           BIGINT,
    lignes_r           BIGINT,
    lignes_w           BIGINT,
    lignes_u           BIGINT,
    erreurs_e          BIGINT
);
