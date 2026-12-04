/* 1. Vue des nettoyages de la femme de chambre connectee
   Chaque employe consulte uniquement ses nettoyages.
*/

CREATE OR REPLACE VIEW v_mes_nettoyages AS
    SELECT
        n.idnettoyage,
        n.numchambre,
        n.date_nettoyage,
        n.idemploye,
        n.nombre_nettoyages,
        n.observation,
        n.etatnet
    FROM
        nettoyage n
    WHERE
        n.idemploye IN (
            SELECT
                u.idemploye
            FROM
                utilisateur u
            WHERE
                upper(u.login) = upper(sys_context('USERENV', 'SESSION_USER'))
        )
WITH CHECK OPTION;


/* 2. Vue des reservations pour la reception */

CREATE OR REPLACE VIEW v_reservations_recep AS
    SELECT
        r.numreserv,
        r.idclt,
        c.nomclt,
        c.prenomclt,
        r.numchambre,
        ch.typechambre,
        r.nbrpersonne,
        r.date_arrivee,
        r.date_depart,
        r.date_reservation,
        r.statut,
        r.montant_total,
        r.montant_reserv
    FROM
             reservation r
        JOIN client  c ON r.idclt = c.idclt
        JOIN chambre ch ON r.numchambre = ch.numchambre
WITH READ ONLY;


/* 3. Vue des clients pour la reception */

CREATE OR REPLACE VIEW v_clients_recep AS
    SELECT
        idclt,
        nomclt,
        prenomclt,
        telclt,
        emailclt
    FROM
        client
WITH READ ONLY;


/* 4. Vue des chambres pour consultation */

CREATE OR REPLACE VIEW v_chambres_conso AS
    SELECT
        numchambre,
        typechambre,
        capacite,
        position_mer,
        prix_nuit,
        statut
    FROM
        chambre
WITH READ ONLY;


/* VERIFICATION DES VUES CREEES */

SELECT
    view_name
FROM
    user_views
WHERE
    view_name IN ( 'V_MES_NETTOYAGES', 'V_RESERVATIONS_RECEP', 'V_CLIENTS_RECEP', 'V_CHAMBRES_CONSO' )
ORDER BY
    view_name;


/* TEST DES VUES */

SELECT
    *
FROM
    v_mes_nettoyages;

SELECT
    *
FROM
    v_reservations_recep;

SELECT
    *
FROM
    v_clients_recep;

SELECT
    *
FROM
    v_chambres_conso;