-- Vues de restitution (SQL pur, hors perimetre ETL) : repondent aux trois phrases de la direction.

-- 1. "combien on a vendu, a qui, et sur quelles references" : CA mensuel par canal et reference
CREATE OR REPLACE VIEW v_ca_mensuel AS
SELECT 'web' AS canal, date_trunc('month', c.date_commande)::date AS mois, l.reference, SUM(l.montant) AS ca_net, SUM(l.quantite) AS quantite
FROM fait_commande_web c JOIN fait_commande_web_ligne l USING (numero_commande)
WHERE c.statut = 'livree'
GROUP BY 1,2,3
UNION ALL
SELECT 'cremier', date_trunc('month', date_livraison)::date, reference, SUM(montant), SUM(quantite)
FROM fait_livraison
GROUP BY 1,2,3;

-- 2. "un cremier decroche" : CA net par cremier et par mois, et variation face a la moyenne des mois precedents
CREATE OR REPLACE VIEW v_activite_cremier AS
WITH m AS (
    SELECT c.code_cremier, c.raison_sociale, mois.mois,
           COALESCE(SUM(f.montant),0) AS ca_net
    FROM dim_cremier c
    CROSS JOIN (SELECT DISTINCT date_trunc('month', date_livraison)::date AS mois FROM fait_livraison) mois
    LEFT JOIN fait_livraison f ON f.code_cremier = c.code_cremier AND date_trunc('month', f.date_livraison)::date = mois.mois
    GROUP BY 1,2,3)
SELECT *, AVG(ca_net) OVER (PARTITION BY code_cremier ORDER BY mois ROWS BETWEEN 3 PRECEDING AND 1 PRECEDING) AS moyenne_mois_precedents
FROM m;
-- Exemple : SELECT * FROM v_activite_cremier WHERE ca_net = 0 AND mois = '2026-01-01';
