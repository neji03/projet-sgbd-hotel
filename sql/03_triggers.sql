/* =====================================================================
   03_TRIGGERS.SQL (version corrigee) - a lancer APRES 02_donnees.sql
   ===================================================================== */

-- ============================================================
-- 1. HISTORIQUE DES CONNEXIONS (table + sequence)
-- ============================================================
CREATE TABLE HISTORIQUE_CONNEXION (
    ID_CONNEXION   NUMBER PRIMARY KEY,
    LOGIN_USER     VARCHAR2(30),
    DATE_EVENEMENT DATE DEFAULT SYSDATE,
    TYPE_EVENEMENT VARCHAR2(20)
);

CREATE SEQUENCE SEQ_HIST_CONNEXION START WITH 1 INCREMENT BY 1 NOCACHE NOCYCLE;

-- ============================================================
-- 2. TRIGGER LOGON : AFTER LOGON (un LOGON ne peut etre que AFTER)
-- IMPORTANT : le bloc EXCEPTION evite qu'une erreur dans le trigger
-- t'empeche de te connecter.
-- ============================================================
CREATE OR REPLACE TRIGGER TRG_LOGON_HOTEL
AFTER LOGON ON SCHEMA
DECLARE
    PRAGMA AUTONOMOUS_TRANSACTION;
BEGIN
    INSERT INTO HISTORIQUE_CONNEXION (ID_CONNEXION, LOGIN_USER, DATE_EVENEMENT, TYPE_EVENEMENT)
    VALUES (SEQ_HIST_CONNEXION.NEXTVAL, SYS_CONTEXT('USERENV','SESSION_USER'), SYSDATE, 'CONNEXION');
    COMMIT;
EXCEPTION
    WHEN OTHERS THEN NULL;
END;
/

-- ============================================================
-- 3. TRIGGER LOGOFF : BEFORE LOGOFF (un LOGOFF ne peut etre que BEFORE)
-- ============================================================
CREATE OR REPLACE TRIGGER TRG_LOGOFF_HOTEL
BEFORE LOGOFF ON SCHEMA
DECLARE
    PRAGMA AUTONOMOUS_TRANSACTION;
BEGIN
    INSERT INTO HISTORIQUE_CONNEXION (ID_CONNEXION, LOGIN_USER, DATE_EVENEMENT, TYPE_EVENEMENT)
    VALUES (SEQ_HIST_CONNEXION.NEXTVAL, SYS_CONTEXT('USERENV','SESSION_USER'), SYSDATE, 'DECONNEXION');
    COMMIT;
EXCEPTION
    WHEN OTHERS THEN NULL;
END;
/

-- ============================================================
-- 4. DATES DE RESERVATION
-- - au moins 1 nuitee
-- - arrivee >= aujourd'hui, mais SEULEMENT pour une reservation
--   CONFIRMEE (sinon on ne pourrait plus enregistrer les sejours termines)
-- ============================================================
CREATE OR REPLACE TRIGGER TRG_RESERVATION_DATES
BEFORE INSERT OR UPDATE OF DATE_ARRIVEE, DATE_DEPART ON RESERVATION
FOR EACH ROW
BEGIN
    IF TRUNC(:NEW.DATE_DEPART) <= TRUNC(:NEW.DATE_ARRIVEE) THEN
        RAISE_APPLICATION_ERROR(-20002,
            'La reservation doit comporter au moins une nuitee.');
    END IF;

    IF :NEW.STATUT = 'CONFIRMEE'
       AND (INSERTING OR :NEW.DATE_ARRIVEE <> :OLD.DATE_ARRIVEE)
       AND TRUNC(:NEW.DATE_ARRIVEE) < TRUNC(SYSDATE) THEN
        RAISE_APPLICATION_ERROR(-20001,
            'La date d''arrivee doit etre aujourd''hui ou dans le futur.');
    END IF;
END;
/

-- ============================================================
-- 5. STATUT DE LA CHAMBRE
-- Corrections par rapport a ta version :
--  * on ne touche JAMAIS a une chambre en MAINTENANCE
--  * la chambre redevient DISPONIBLE seulement si la reservation etait
--    CONFIRMEE et que son sejour avait deja commence (sinon l'annulation
--    d'une reservation FUTURE liberait une chambre occupee par un autre client)
-- Limite : un trigger reagit a un evenement, pas a l'heure qui passe.
-- Le passage a OCCUPEE "des le debut du sejour" a un jour futur sera
-- fait par la procedure de check-in du package (lancee chaque jour).
-- ============================================================
CREATE OR REPLACE TRIGGER TRG_CHAMBRE_STATUT
AFTER INSERT OR UPDATE OF STATUT, DATE_ARRIVEE, DATE_DEPART ON RESERVATION
FOR EACH ROW
BEGIN
    IF :NEW.STATUT = 'CONFIRMEE'
       AND TRUNC(:NEW.DATE_ARRIVEE) <= TRUNC(SYSDATE)
       AND TRUNC(:NEW.DATE_DEPART)  >  TRUNC(SYSDATE) THEN

        UPDATE CHAMBRE SET STATUT = 'OCCUPEE'
        WHERE NUMCHAMBRE = :NEW.NUMCHAMBRE AND STATUT = 'DISPONIBLE';

    ELSIF :OLD.STATUT = 'CONFIRMEE'
       AND :NEW.STATUT IN ('TERMINEE','ANNULEE','NoShow')
       AND TRUNC(:OLD.DATE_ARRIVEE) <= TRUNC(SYSDATE) THEN

        UPDATE CHAMBRE SET STATUT = 'DISPONIBLE'
        WHERE NUMCHAMBRE = :NEW.NUMCHAMBRE AND STATUT = 'OCCUPEE';

    END IF;
END;
/

-- ============================================================
-- 6. HISTORIQUE DES RESERVATIONS
-- Correction : deux IF independants (avec ELSIF, un changement de
-- dates ET une annulation en meme temps n'enregistrait que le premier)
-- ============================================================
CREATE OR REPLACE TRIGGER TRG_MVT_RESERVATION
AFTER UPDATE OF DATE_ARRIVEE, DATE_DEPART, STATUT ON RESERVATION
FOR EACH ROW
BEGIN
    IF :OLD.DATE_ARRIVEE <> :NEW.DATE_ARRIVEE OR :OLD.DATE_DEPART <> :NEW.DATE_DEPART THEN
        INSERT INTO MOUVEMENTS_RESERVATION
            (IDMVT, DATE_MVT, NUMRESERV, IDCLT, MONTANT_RESERV, DATE_DEB, DATE_FIN, TYPE_MVT)
        VALUES
            (SEQ_MOUVEMENT.NEXTVAL, SYSDATE, :NEW.NUMRESERV, :NEW.IDCLT, :NEW.MONTANT_RESERV,
             :OLD.DATE_ARRIVEE, :OLD.DATE_DEPART, 'MODIFICATION');
    END IF;

    IF :OLD.STATUT <> 'ANNULEE' AND :NEW.STATUT = 'ANNULEE' THEN
        INSERT INTO MOUVEMENTS_RESERVATION
            (IDMVT, DATE_MVT, NUMRESERV, IDCLT, MONTANT_RESERV, DATE_DEB, DATE_FIN, TYPE_MVT)
        VALUES
            (SEQ_MOUVEMENT.NEXTVAL, SYSDATE, :NEW.NUMRESERV, :NEW.IDCLT, :NEW.MONTANT_RESERV,
             :OLD.DATE_ARRIVEE, :OLD.DATE_DEPART, 'ANNULATION');
    END IF;
END;
/

-- ============================================================
-- 7. ORDRE DES ETATS DE NETTOYAGE
-- PROGRAMMER -> ENCOURS -> TERMINER ; annulation logique possible
-- ENCOURS -> TERMINER seulement le jour meme (regle du sujet)
-- ============================================================
CREATE OR REPLACE TRIGGER TRG_NETTOYAGE_ETAT
BEFORE UPDATE OF ETATNET ON NETTOYAGE
FOR EACH ROW
BEGIN
    IF :OLD.ETATNET = :NEW.ETATNET THEN
        RETURN;
    END IF;

    IF :OLD.ETATNET = 'PROGRAMMER' AND :NEW.ETATNET IN ('ENCOURS','ANNULER') THEN
        NULL;
    ELSIF :OLD.ETATNET = 'ENCOURS' AND :NEW.ETATNET = 'ANNULER' THEN
        NULL;
    ELSIF :OLD.ETATNET = 'ENCOURS' AND :NEW.ETATNET = 'TERMINER' THEN
        IF TRUNC(:OLD.DATE_NETTOYAGE) <> TRUNC(SYSDATE) THEN
            RAISE_APPLICATION_ERROR(-20006,
                'Un nettoyage ne peut passer a TERMINER que le jour meme.');
        END IF;
    ELSE
        RAISE_APPLICATION_ERROR(-20003,
            'Transition interdite : respecter l''ordre des etats.');
    END IF;
END;
/

-- ============================================================
-- 8. TRIGGER COMPOSE : CONTROLES DES NETTOYAGES
-- Correction de ta version : l'observation n'est obligatoire que pour
-- un 2e nettoyage de LA MEME CHAMBRE, par le MEME employe, le MEME jour
-- (ta version comptait tous les nettoyages de l'employe : elle aurait
--  refuse toute journee normale avec plusieurs chambres).
-- Le controle est fait en AFTER STATEMENT pour eviter l'erreur
-- "mutating table" (ORA-04091).
-- ============================================================
CREATE OR REPLACE TRIGGER TRG_NETTOYAGE_CONTROLES
FOR INSERT OR UPDATE OF IDEMPLOYE, DATE_NETTOYAGE, NUMCHAMBRE, OBSERVATION
ON NETTOYAGE
COMPOUND TRIGGER

    TYPE T_LIGNE IS RECORD (
        ID_NET  NUMBER,
        ID_EMP  NUMBER,
        CHAMBRE VARCHAR2(10),
        JOUR    DATE,
        PERIODE NUMBER,
        OBS     VARCHAR2(255)
    );
    TYPE T_TABLE IS TABLE OF T_LIGNE INDEX BY PLS_INTEGER;

    G_LIGNES T_TABLE;
    G_NOMBRE PLS_INTEGER := 0;

    AFTER EACH ROW IS
    BEGIN
        G_NOMBRE := G_NOMBRE + 1;
        G_LIGNES(G_NOMBRE).ID_NET  := :NEW.IDNETTOYAGE;
        G_LIGNES(G_NOMBRE).ID_EMP  := :NEW.IDEMPLOYE;
        G_LIGNES(G_NOMBRE).CHAMBRE := :NEW.NUMCHAMBRE;
        G_LIGNES(G_NOMBRE).JOUR    := TRUNC(:NEW.DATE_NETTOYAGE);
        G_LIGNES(G_NOMBRE).OBS     := :NEW.OBSERVATION;
        IF TO_NUMBER(TO_CHAR(:NEW.DATE_NETTOYAGE,'HH24')) < 12 THEN
            G_LIGNES(G_NOMBRE).PERIODE := 1;
        ELSE
            G_LIGNES(G_NOMBRE).PERIODE := 2;
        END IF;
    END AFTER EACH ROW;

    AFTER STATEMENT IS
        V_NB NUMBER;
    BEGIN
        FOR I IN 1 .. G_NOMBRE LOOP

            -- (a) meme chambre, meme employe, meme jour, deja nettoye avant ?
            SELECT COUNT(*) INTO V_NB
            FROM NETTOYAGE
            WHERE IDEMPLOYE = G_LIGNES(I).ID_EMP
              AND NUMCHAMBRE = G_LIGNES(I).CHAMBRE
              AND TRUNC(DATE_NETTOYAGE) = G_LIGNES(I).JOUR
              AND IDNETTOYAGE < G_LIGNES(I).ID_NET
              AND ETATNET <> 'ANNULER';

            IF V_NB > 0 AND TRIM(G_LIGNES(I).OBS) IS NULL THEN
                RAISE_APPLICATION_ERROR(-20004,
                    'Observation obligatoire pour un 2e nettoyage de la meme chambre le meme jour.');
            END IF;

            -- (b) maximum 5 chambres par employe et par demi-journee
            SELECT COUNT(DISTINCT NUMCHAMBRE) INTO V_NB
            FROM NETTOYAGE
            WHERE IDEMPLOYE = G_LIGNES(I).ID_EMP
              AND TRUNC(DATE_NETTOYAGE) = G_LIGNES(I).JOUR
              AND CASE WHEN TO_NUMBER(TO_CHAR(DATE_NETTOYAGE,'HH24')) < 12 THEN 1 ELSE 2 END
                  = G_LIGNES(I).PERIODE
              AND ETATNET <> 'ANNULER';

            IF V_NB > 5 THEN
                RAISE_APPLICATION_ERROR(-20005,
                    'Maximum 5 chambres par employe et par demi-journee.');
            END IF;

        END LOOP;
    END AFTER STATEMENT;

END TRG_NETTOYAGE_CONTROLES;
/

-- ============================================================
-- 9. VERIFICATIONS
-- ============================================================
SELECT TRIGGER_NAME, STATUS, TRIGGERING_EVENT FROM USER_TRIGGERS ORDER BY TRIGGER_NAME;

SELECT NAME, TYPE, LINE, POSITION, TEXT
FROM USER_ERRORS WHERE TYPE = 'TRIGGER' ORDER BY NAME, SEQUENCE;
