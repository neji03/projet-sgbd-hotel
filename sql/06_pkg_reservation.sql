/* =====================================================================
   06_PKG_RESERVATION.SQL : cas d'utilisation "Gestion des reservations"
   Ajouter / Modifier les dates / Paiement / Annuler / Terminer / Chercher
   + taches du jour : annulation automatique, check-in, rappels
   ===================================================================== */

CREATE OR REPLACE PACKAGE pkg_reservation AS
    c_heure_debut CONSTANT NUMBER := 8;    -- horaires du receptionniste
    c_heure_fin   CONSTANT NUMBER := 20;

    FUNCTION f_chambre_libre(p_chambre VARCHAR2, p_arrivee DATE, p_depart DATE,
                             p_exclure NUMBER DEFAULT NULL) RETURN BOOLEAN;

    PROCEDURE p_ajouter(p_idclt NUMBER, p_chambre VARCHAR2, p_nbpers NUMBER,
                        p_arrivee DATE, p_depart DATE, p_acompte NUMBER,
                        p_numreserv OUT NUMBER);
    PROCEDURE p_modifier_dates(p_numreserv NUMBER, p_arrivee DATE, p_depart DATE);
    PROCEDURE p_enregistrer_paiement(p_numreserv NUMBER, p_montant NUMBER);
    PROCEDURE p_annuler(p_numreserv NUMBER);
    PROCEDURE p_terminer(p_numreserv NUMBER);

    PROCEDURE p_annuler_non_payees;                      -- tache du jour
    PROCEDURE p_checkin_jour;                            -- tache du jour
    PROCEDURE p_rappel_arrivees(p_jours NUMBER DEFAULT 2);

    FUNCTION f_chercher(p_numreserv NUMBER DEFAULT NULL, p_idclt NUMBER DEFAULT NULL,
                        p_chambre VARCHAR2 DEFAULT NULL, p_date DATE DEFAULT NULL,
                        p_operateur VARCHAR2 DEFAULT 'ET') RETURN SYS_REFCURSOR;
    PROCEDURE p_lister(p_numreserv NUMBER DEFAULT NULL, p_idclt NUMBER DEFAULT NULL,
                       p_chambre VARCHAR2 DEFAULT NULL, p_date DATE DEFAULT NULL,
                       p_operateur VARCHAR2 DEFAULT 'ET');
END pkg_reservation;
/

CREATE OR REPLACE PACKAGE BODY pkg_reservation AS

    -- ---------- prive : controle du profil ----------
    -- p_chef_seulement = TRUE : administrateur ou chef
    -- sinon : + receptionniste, mais seulement pendant ses heures de travail
    PROCEDURE verifier_role(p_chef_seulement BOOLEAN) IS
        v_role VARCHAR2(30) := NVL(f_role_courant,'?');
        v_h    NUMBER := TO_NUMBER(TO_CHAR(SYSDATE,'HH24'));
    BEGIN
        IF p_chef_seulement THEN
            IF v_role NOT IN ('ADMINISTRATEUR','CHEF RECEPTIONNISTE') THEN
                RAISE_APPLICATION_ERROR(-20200, pkg_messages.c_droit_refuse);
            END IF;
        ELSE
            IF v_role NOT IN ('ADMINISTRATEUR','CHEF RECEPTIONNISTE','RECEPTIONNISTE') THEN
                RAISE_APPLICATION_ERROR(-20200, pkg_messages.c_droit_refuse);
            END IF;
            IF v_role = 'RECEPTIONNISTE' AND (v_h < c_heure_debut OR v_h >= c_heure_fin) THEN
                RAISE_APPLICATION_ERROR(-20201, pkg_messages.c_hors_horaires);
            END IF;
        END IF;
    END verifier_role;

    -- ---------- disponibilite d'une chambre ----------
    -- Deux sejours se chevauchent si : arrivee1 < depart2 ET depart1 > arrivee2.
    -- (depart le matin / arrivee l'apres-midi du meme jour = pas de conflit)
    FUNCTION f_chambre_libre(p_chambre VARCHAR2, p_arrivee DATE, p_depart DATE,
                             p_exclure NUMBER DEFAULT NULL) RETURN BOOLEAN IS
        v_statut CHAMBRE.STATUT%TYPE;
        v_nb     NUMBER;
    BEGIN
        SELECT STATUT INTO v_statut FROM CHAMBRE WHERE NUMCHAMBRE = p_chambre;
        IF v_statut = 'MAINTENANCE' THEN
            RETURN FALSE;
        END IF;

        SELECT COUNT(*) INTO v_nb
        FROM RESERVATION
        WHERE NUMCHAMBRE = p_chambre
          AND STATUT = 'CONFIRMEE'
          AND TRUNC(DATE_ARRIVEE) < TRUNC(p_depart)
          AND TRUNC(DATE_DEPART)  > TRUNC(p_arrivee)
          AND (p_exclure IS NULL OR NUMRESERV <> p_exclure);
        RETURN v_nb = 0;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RETURN FALSE;
    END f_chambre_libre;

    -- ---------- AJOUTER ----------
    PROCEDURE p_ajouter(p_idclt NUMBER, p_chambre VARCHAR2, p_nbpers NUMBER,
                        p_arrivee DATE, p_depart DATE, p_acompte NUMBER,
                        p_numreserv OUT NUMBER) IS
        v_nb    NUMBER;
        v_cap   CHAMBRE.CAPACITE%TYPE;
        v_prix  CHAMBRE.PRIX_NUIT%TYPE;
        v_nuits NUMBER;
        v_total NUMBER;
    BEGIN
        verifier_role(FALSE);

        SELECT COUNT(*) INTO v_nb FROM CLIENT WHERE IDCLT = p_idclt;
        IF v_nb = 0 THEN
            RAISE_APPLICATION_ERROR(-20210, pkg_messages.c_client_inconnu);
        END IF;

        -- FOR UPDATE : verrouille la chambre le temps de la transaction, pour que
        -- deux receptionnistes ne reservent pas la meme chambre en meme temps
        BEGIN
            SELECT CAPACITE, PRIX_NUIT INTO v_cap, v_prix
            FROM CHAMBRE WHERE NUMCHAMBRE = p_chambre FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20211, pkg_messages.c_chambre_inconnue);
        END;

        v_nuits := TRUNC(p_depart) - TRUNC(p_arrivee);
        IF v_nuits < 1 THEN
            RAISE_APPLICATION_ERROR(-20212, pkg_messages.c_une_nuitee);
        END IF;
        IF TRUNC(p_arrivee) < TRUNC(SYSDATE) THEN
            RAISE_APPLICATION_ERROR(-20213, pkg_messages.c_arrivee_passee);
        END IF;
        IF p_nbpers IS NULL OR p_nbpers < 1 OR p_nbpers > v_cap THEN
            RAISE_APPLICATION_ERROR(-20214, pkg_messages.c_capacite_depassee
                                            || ' (capacite : ' || v_cap || ')');
        END IF;

        v_total := v_nuits * v_prix;
        IF p_acompte IS NULL OR p_acompte < 0 OR p_acompte > v_total THEN
            RAISE_APPLICATION_ERROR(-20215, 'Acompte invalide : il doit etre compris entre 0 et '
                                            || v_total || ' DT.');
        END IF;

        IF NOT f_chambre_libre(p_chambre, p_arrivee, p_depart) THEN
            RAISE_APPLICATION_ERROR(-20217, pkg_messages.c_chambre_indispo);
        END IF;

        p_numreserv := seq_reservation.NEXTVAL;
        INSERT INTO RESERVATION (NUMRESERV, IDCLT, NUMCHAMBRE, NBRPERSONNE, DATE_ARRIVEE, DATE_DEPART,
                                 DATE_RESERVATION, STATUT, MONTANT_TOTAL, MONTANT_RESERV)
        VALUES (p_numreserv, p_idclt, p_chambre, p_nbpers, TRUNC(p_arrivee), TRUNC(p_depart),
                SYSDATE, 'CONFIRMEE', v_total, p_acompte);
        COMMIT;

        pkg_messages.p_notifier(p_idclt, pkg_messages.f_msg_confirmation(p_numreserv));
    END p_ajouter;

    -- ---------- MODIFIER LES DATES (nouvelle verification de disponibilite) ----------
    PROCEDURE p_modifier_dates(p_numreserv NUMBER, p_arrivee DATE, p_depart DATE) IS
        v_r     RESERVATION%ROWTYPE;
        v_prix  CHAMBRE.PRIX_NUIT%TYPE;
        v_nuits NUMBER;
        v_total NUMBER;
    BEGIN
        verifier_role(FALSE);

        BEGIN
            SELECT * INTO v_r FROM RESERVATION WHERE NUMRESERV = p_numreserv FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20220, pkg_messages.c_resa_inconnue);
        END;
        IF v_r.STATUT <> 'CONFIRMEE' THEN
            RAISE_APPLICATION_ERROR(-20221, pkg_messages.c_resa_non_confirmee);
        END IF;

        v_nuits := TRUNC(p_depart) - TRUNC(p_arrivee);
        IF v_nuits < 1 THEN
            RAISE_APPLICATION_ERROR(-20212, pkg_messages.c_une_nuitee);
        END IF;
        -- on ne peut pas deplacer l'arrivee dans le passe (sauf la laisser telle quelle)
        IF TRUNC(p_arrivee) < TRUNC(SYSDATE) AND TRUNC(p_arrivee) <> TRUNC(v_r.DATE_ARRIVEE) THEN
            RAISE_APPLICATION_ERROR(-20213, pkg_messages.c_arrivee_passee);
        END IF;

        SELECT PRIX_NUIT INTO v_prix FROM CHAMBRE WHERE NUMCHAMBRE = v_r.NUMCHAMBRE FOR UPDATE;

        -- on exclut la reservation elle-meme, sinon elle serait en conflit avec elle-meme
        IF NOT f_chambre_libre(v_r.NUMCHAMBRE, p_arrivee, p_depart, p_numreserv) THEN
            RAISE_APPLICATION_ERROR(-20217, pkg_messages.c_chambre_indispo);
        END IF;

        v_total := v_nuits * v_prix;
        IF v_r.MONTANT_RESERV > v_total THEN
            RAISE_APPLICATION_ERROR(-20225, 'L''acompte verse depasse le nouveau total (' || v_total || ' DT).');
        END IF;

        -- l'historique est ecrit par le trigger TRG_MVT_RESERVATION
        UPDATE RESERVATION
        SET DATE_ARRIVEE = TRUNC(p_arrivee), DATE_DEPART = TRUNC(p_depart), MONTANT_TOTAL = v_total
        WHERE NUMRESERV = p_numreserv;
        COMMIT;

        pkg_messages.p_afficher('Reservation ' || p_numreserv || ' modifiee : du '
            || TO_CHAR(p_arrivee,'DD/MM/YYYY') || ' au ' || TO_CHAR(p_depart,'DD/MM/YYYY')
            || ', nouveau total ' || v_total || ' DT.');
    END p_modifier_dates;

    -- ---------- PAIEMENT (de l'acompte) ----------
    PROCEDURE p_enregistrer_paiement(p_numreserv NUMBER, p_montant NUMBER) IS
        v_r RESERVATION%ROWTYPE;
    BEGIN
        verifier_role(FALSE);
        BEGIN
            SELECT * INTO v_r FROM RESERVATION WHERE NUMRESERV = p_numreserv FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20220, pkg_messages.c_resa_inconnue);
        END;
        IF v_r.STATUT <> 'CONFIRMEE' THEN
            RAISE_APPLICATION_ERROR(-20221, pkg_messages.c_resa_non_confirmee);
        END IF;
        IF p_montant IS NULL OR p_montant <= 0 OR v_r.MONTANT_RESERV + p_montant > v_r.MONTANT_TOTAL THEN
            RAISE_APPLICATION_ERROR(-20226, 'Montant invalide : reste a payer = '
                                            || (v_r.MONTANT_TOTAL - v_r.MONTANT_RESERV) || ' DT.');
        END IF;

        UPDATE RESERVATION SET MONTANT_RESERV = MONTANT_RESERV + p_montant WHERE NUMRESERV = p_numreserv;
        COMMIT;
        pkg_messages.p_afficher('Paiement de ' || p_montant || ' DT enregistre pour la reservation ' || p_numreserv);
    END p_enregistrer_paiement;

    -- ---------- ANNULER (manuellement : chef / administrateur, annulation LOGIQUE) ----------
    PROCEDURE p_annuler(p_numreserv NUMBER) IS
        v_r RESERVATION%ROWTYPE;
    BEGIN
        verifier_role(TRUE);
        BEGIN
            SELECT * INTO v_r FROM RESERVATION WHERE NUMRESERV = p_numreserv FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20220, pkg_messages.c_resa_inconnue);
        END;
        IF v_r.STATUT <> 'CONFIRMEE' THEN
            RAISE_APPLICATION_ERROR(-20221, pkg_messages.c_resa_non_confirmee);
        END IF;
        -- condition d'annulation de l'hotel : le client doit avoir prevenu a l'avance
        IF TRUNC(v_r.DATE_ARRIVEE) <= TRUNC(SYSDATE) THEN
            RAISE_APPLICATION_ERROR(-20231, pkg_messages.c_annul_impossible);
        END IF;

        UPDATE RESERVATION SET STATUT = 'ANNULEE' WHERE NUMRESERV = p_numreserv;
        COMMIT;
        pkg_messages.p_notifier(v_r.IDCLT, pkg_messages.f_msg_annulation(p_numreserv, 'MANUELLE'));
    END p_annuler;

    -- ---------- TERMINER (depart du client) ----------
    PROCEDURE p_terminer(p_numreserv NUMBER) IS
        v_r RESERVATION%ROWTYPE;
    BEGIN
        verifier_role(FALSE);
        BEGIN
            SELECT * INTO v_r FROM RESERVATION WHERE NUMRESERV = p_numreserv FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20220, pkg_messages.c_resa_inconnue);
        END;
        IF v_r.STATUT <> 'CONFIRMEE' THEN
            RAISE_APPLICATION_ERROR(-20221, pkg_messages.c_resa_non_confirmee);
        END IF;
        IF TRUNC(v_r.DATE_ARRIVEE) > TRUNC(SYSDATE) THEN
            RAISE_APPLICATION_ERROR(-20232, 'Le sejour n''a pas encore commence.');
        END IF;

        -- le trigger TRG_CHAMBRE_STATUT remet la chambre a DISPONIBLE
        UPDATE RESERVATION SET STATUT = 'TERMINEE' WHERE NUMRESERV = p_numreserv;
        COMMIT;
        pkg_messages.p_afficher('Sejour termine : reservation ' || p_numreserv
                                || ', chambre ' || v_r.NUMCHAMBRE || ' liberee.');
    END p_terminer;

    -- ---------- TACHE DU JOUR : annulation automatique ----------
    -- Une reservation CONFIRMEE dont l'acompte est reste a 0 est annulee
    -- le jour de l'arrivee (la chambre redevient reservable).
    PROCEDURE p_annuler_non_payees IS
        v_n NUMBER := 0;
    BEGIN
        verifier_role(TRUE);
        FOR r IN (SELECT NUMRESERV, IDCLT FROM RESERVATION
                  WHERE STATUT = 'CONFIRMEE'
                    AND TRUNC(DATE_ARRIVEE) = TRUNC(SYSDATE)
                    AND MONTANT_RESERV = 0) LOOP
            UPDATE RESERVATION SET STATUT = 'ANNULEE' WHERE NUMRESERV = r.NUMRESERV;
            pkg_messages.p_notifier(r.IDCLT, pkg_messages.f_msg_annulation(r.NUMRESERV, 'AUTO'));
            v_n := v_n + 1;
        END LOOP;
        COMMIT;
        pkg_messages.p_afficher(v_n || ' reservation(s) annulee(s) automatiquement (pas de paiement).');
    END p_annuler_non_payees;

    -- ---------- TACHE DU JOUR : check-in ----------
    -- Un trigger ne se declenche pas "quand le temps passe" : cette procedure,
    -- lancee chaque matin, passe a OCCUPEE les chambres dont le sejour commence.
    PROCEDURE p_checkin_jour IS
        v_n NUMBER;
    BEGIN
        verifier_role(TRUE);
        UPDATE CHAMBRE c SET STATUT = 'OCCUPEE'
        WHERE c.STATUT = 'DISPONIBLE'
          AND EXISTS (SELECT 1 FROM RESERVATION r
                      WHERE r.NUMCHAMBRE = c.NUMCHAMBRE
                        AND r.STATUT = 'CONFIRMEE'
                        AND TRUNC(r.DATE_ARRIVEE) <= TRUNC(SYSDATE)
                        AND TRUNC(r.DATE_DEPART)  >  TRUNC(SYSDATE));
        v_n := SQL%ROWCOUNT;
        COMMIT;
        pkg_messages.p_afficher(v_n || ' chambre(s) passee(s) a OCCUPEE.');
    END p_checkin_jour;

    -- ---------- RAPPELS avant l'arrivee ----------
    PROCEDURE p_rappel_arrivees(p_jours NUMBER DEFAULT 2) IS
        v_n NUMBER := 0;
    BEGIN
        verifier_role(FALSE);
        FOR r IN (SELECT NUMRESERV, IDCLT FROM RESERVATION
                  WHERE STATUT = 'CONFIRMEE'
                    AND TRUNC(DATE_ARRIVEE) BETWEEN TRUNC(SYSDATE) + 1 AND TRUNC(SYSDATE) + p_jours
                  ORDER BY DATE_ARRIVEE) LOOP
            pkg_messages.p_notifier(r.IDCLT, pkg_messages.f_msg_rappel(r.NUMRESERV));
            v_n := v_n + 1;
        END LOOP;
        IF v_n = 0 THEN
            pkg_messages.p_afficher('Aucune arrivee dans les ' || p_jours || ' prochains jours.');
        END IF;
    END p_rappel_arrivees;

    -- ---------- CHERCHER : par numero, client, chambre, date ; ET ou OU ----------
    FUNCTION f_chercher(p_numreserv NUMBER DEFAULT NULL, p_idclt NUMBER DEFAULT NULL,
                        p_chambre VARCHAR2 DEFAULT NULL, p_date DATE DEFAULT NULL,
                        p_operateur VARCHAR2 DEFAULT 'ET') RETURN SYS_REFCURSOR IS
        v_rc   SYS_REFCURSOR;
        v_op   VARCHAR2(2)  := UPPER(NVL(p_operateur,'ET'));
        v_role VARCHAR2(30) := NVL(f_role_courant,'?');
        v_voit_annulees NUMBER := 0;
    BEGIN
        IF v_role NOT IN ('ADMINISTRATEUR','CHEF RECEPTIONNISTE','RECEPTIONNISTE') THEN
            RAISE_APPLICATION_ERROR(-20200, pkg_messages.c_droit_refuse);
        END IF;
        IF v_op NOT IN ('ET','OU') THEN
            RAISE_APPLICATION_ERROR(-20240, 'Operateur invalide : utiliser ET ou OU.');
        END IF;
        -- suppression logique : seules les chefs voient les reservations annulees
        IF v_role IN ('ADMINISTRATEUR','CHEF RECEPTIONNISTE') THEN
            v_voit_annulees := 1;
        END IF;

        OPEN v_rc FOR
            SELECT r.NUMRESERV, c.NOMCLT, c.PRENOMCLT, r.NUMCHAMBRE, r.NBRPERSONNE,
                   r.DATE_ARRIVEE, r.DATE_DEPART, r.STATUT, r.MONTANT_TOTAL, r.MONTANT_RESERV
            FROM RESERVATION r JOIN CLIENT c ON c.IDCLT = r.IDCLT
            WHERE (v_voit_annulees = 1 OR r.STATUT <> 'ANNULEE')
              AND (
                    ( v_op = 'ET'
                      AND (p_numreserv IS NULL OR r.NUMRESERV  = p_numreserv)
                      AND (p_idclt     IS NULL OR r.IDCLT      = p_idclt)
                      AND (p_chambre   IS NULL OR r.NUMCHAMBRE = p_chambre)
                      AND (p_date      IS NULL OR TRUNC(p_date) BETWEEN TRUNC(r.DATE_ARRIVEE) AND TRUNC(r.DATE_DEPART)) )
                 OR ( v_op = 'OU'
                      AND (   (p_numreserv IS NOT NULL AND r.NUMRESERV  = p_numreserv)
                           OR (p_idclt     IS NOT NULL AND r.IDCLT      = p_idclt)
                           OR (p_chambre   IS NOT NULL AND r.NUMCHAMBRE = p_chambre)
                           OR (p_date      IS NOT NULL AND TRUNC(p_date) BETWEEN TRUNC(r.DATE_ARRIVEE) AND TRUNC(r.DATE_DEPART)) ) )
                  )
            ORDER BY r.DATE_ARRIVEE, r.NUMRESERV;
        RETURN v_rc;
    END f_chercher;

    PROCEDURE p_lister(p_numreserv NUMBER DEFAULT NULL, p_idclt NUMBER DEFAULT NULL,
                       p_chambre VARCHAR2 DEFAULT NULL, p_date DATE DEFAULT NULL,
                       p_operateur VARCHAR2 DEFAULT 'ET') IS
        v_rc  SYS_REFCURSOR;
        v_num NUMBER; v_nom VARCHAR2(50); v_pre VARCHAR2(50); v_ch VARCHAR2(10); v_nb NUMBER;
        v_a   DATE; v_d DATE; v_st VARCHAR2(20); v_tot NUMBER; v_ac NUMBER;
        v_n   NUMBER := 0;
    BEGIN
        v_rc := f_chercher(p_numreserv, p_idclt, p_chambre, p_date, p_operateur);
        LOOP
            FETCH v_rc INTO v_num, v_nom, v_pre, v_ch, v_nb, v_a, v_d, v_st, v_tot, v_ac;
            EXIT WHEN v_rc%NOTFOUND;
            v_n := v_n + 1;
            DBMS_OUTPUT.PUT_LINE('#' || v_num || ' | ' || TRIM(v_nom || ' ' || v_pre) || ' | chambre ' || v_ch
                || ' | ' || v_nb || ' pers. | ' || TO_CHAR(v_a,'DD/MM/YYYY') || ' -> ' || TO_CHAR(v_d,'DD/MM/YYYY')
                || ' | ' || v_st || ' | total ' || v_tot || ' | acompte ' || v_ac);
        END LOOP;
        CLOSE v_rc;
        IF v_n = 0 THEN
            DBMS_OUTPUT.PUT_LINE('Aucune reservation trouvee.');
        END IF;
    END p_lister;

END pkg_reservation;
/

SELECT NAME, TYPE, LINE, TEXT FROM USER_ERRORS WHERE NAME = 'PKG_RESERVATION';

/* (Facultatif) lancer les taches du jour automatiquement, chaque matin a 07h00.
   Demande le droit CREATE JOB (en SYSTEM : GRANT CREATE JOB TO hotel;) :
BEGIN
  DBMS_SCHEDULER.CREATE_JOB(
    job_name        => 'JOB_TACHES_DU_JOUR',
    job_type        => 'PLSQL_BLOCK',
    job_action      => 'BEGIN pkg_reservation.p_annuler_non_payees; pkg_reservation.p_checkin_jour; END;',
    repeat_interval => 'FREQ=DAILY;BYHOUR=7;BYMINUTE=0',
    enabled         => TRUE);
END;
/
*/
