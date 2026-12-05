/* =====================================================================
   05_PKG_NETTOYAGE.SQL : cas d'utilisation "Gestion du nettoyage"
   Ajouter / Annuler (logique) / Modifier (jour meme) / Chercher
   Les regles sont verifiees DEUX fois : dans le package (message clair)
   et dans les triggers de 03_triggers.sql (filet de securite).
   ===================================================================== */

CREATE OR REPLACE PACKAGE pkg_nettoyage AS
    c_max_chambres CONSTANT NUMBER := 5;

    PROCEDURE p_ajouter(p_chambre VARCHAR2, p_date DATE, p_employe NUMBER,
                        p_observation VARCHAR2 DEFAULT NULL);
    PROCEDURE p_annuler(p_id NUMBER);
    PROCEDURE p_modifier(p_id NUMBER, p_nombre NUMBER DEFAULT NULL,
                         p_etat VARCHAR2 DEFAULT NULL, p_observation VARCHAR2 DEFAULT NULL);

    FUNCTION f_nb_chambres_demi_journee(p_employe NUMBER, p_date DATE) RETURN NUMBER;
    FUNCTION f_nb_nettoyages_effectues(p_chambre VARCHAR2 DEFAULT NULL, p_date DATE DEFAULT NULL,
                                       p_employe NUMBER DEFAULT NULL) RETURN NUMBER;
    FUNCTION f_chercher(p_chambre VARCHAR2 DEFAULT NULL, p_date DATE DEFAULT NULL,
                        p_employe NUMBER DEFAULT NULL) RETURN SYS_REFCURSOR;
    PROCEDURE p_lister(p_chambre VARCHAR2 DEFAULT NULL, p_date DATE DEFAULT NULL,
                       p_employe NUMBER DEFAULT NULL);
    PROCEDURE p_chambres_non_nettoyees(p_date DATE DEFAULT NULL);
END pkg_nettoyage;
/

CREATE OR REPLACE PACKAGE BODY pkg_nettoyage AS

    -- ---------- prive : seuls l'administrateur et le chef ----------
    PROCEDURE verifier_chef IS
    BEGIN
        IF NVL(f_role_courant,'?') NOT IN ('ADMINISTRATEUR','CHEF RECEPTIONNISTE') THEN
            RAISE_APPLICATION_ERROR(-20100, pkg_messages.c_droit_refuse);
        END IF;
    END verifier_chef;

    -- ---------- nombre de chambres d'un employe sur une demi-journee ----------
    FUNCTION f_nb_chambres_demi_journee(p_employe NUMBER, p_date DATE) RETURN NUMBER IS
        v_periode NUMBER := CASE WHEN TO_NUMBER(TO_CHAR(p_date,'HH24')) < 12 THEN 1 ELSE 2 END;
        v_nb      NUMBER;
    BEGIN
        SELECT COUNT(DISTINCT NUMCHAMBRE) INTO v_nb
        FROM NETTOYAGE
        WHERE IDEMPLOYE = p_employe
          AND TRUNC(DATE_NETTOYAGE) = TRUNC(p_date)
          AND CASE WHEN TO_NUMBER(TO_CHAR(DATE_NETTOYAGE,'HH24')) < 12 THEN 1 ELSE 2 END = v_periode
          AND ETATNET <> 'ANNULER';
        RETURN v_nb;
    END f_nb_chambres_demi_journee;

    -- ---------- AJOUTER (affectation par le chef) ----------
    PROCEDURE p_ajouter(p_chambre VARCHAR2, p_date DATE, p_employe NUMBER,
                        p_observation VARCHAR2 DEFAULT NULL) IS
        v_nb      NUMBER;
        v_poste   EMPLOYE.POSTE%TYPE;
        v_statut  EMPLOYE.STATUT%TYPE;
        v_periode NUMBER := CASE WHEN TO_NUMBER(TO_CHAR(p_date,'HH24')) < 12 THEN 1 ELSE 2 END;
    BEGIN
        verifier_chef;

        SELECT COUNT(*) INTO v_nb FROM CHAMBRE WHERE NUMCHAMBRE = p_chambre;
        IF v_nb = 0 THEN
            RAISE_APPLICATION_ERROR(-20110, pkg_messages.c_chambre_inconnue);
        END IF;

        BEGIN
            SELECT POSTE, STATUT INTO v_poste, v_statut FROM EMPLOYE WHERE IDEMPLOYE = p_employe;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20111, pkg_messages.c_emp_invalide);
        END;
        IF UPPER(v_poste) <> 'FEMME DE CHAMBRE' OR v_statut <> 'ACTIF' THEN
            RAISE_APPLICATION_ERROR(-20112, pkg_messages.c_emp_invalide);
        END IF;

        IF TRUNC(p_date) < TRUNC(SYSDATE) THEN
            RAISE_APPLICATION_ERROR(-20113, 'Impossible de programmer un nettoyage dans le passe.');
        END IF;

        -- max 5 chambres par demi-journee (un 2e nettoyage d'une chambre deja
        -- comptee n'augmente pas le nombre de chambres)
        IF f_nb_chambres_demi_journee(p_employe, p_date) >= c_max_chambres THEN
            SELECT COUNT(*) INTO v_nb
            FROM NETTOYAGE
            WHERE IDEMPLOYE = p_employe AND NUMCHAMBRE = p_chambre
              AND TRUNC(DATE_NETTOYAGE) = TRUNC(p_date)
              AND CASE WHEN TO_NUMBER(TO_CHAR(DATE_NETTOYAGE,'HH24')) < 12 THEN 1 ELSE 2 END = v_periode
              AND ETATNET <> 'ANNULER';
            IF v_nb = 0 THEN
                RAISE_APPLICATION_ERROR(-20114, pkg_messages.c_max_chambres);
            END IF;
        END IF;

        -- l'observation obligatoire pour un 2e nettoyage est controlee par le trigger
        INSERT INTO NETTOYAGE (IDNETTOYAGE, NUMCHAMBRE, DATE_NETTOYAGE, IDEMPLOYE,
                               NOMBRE_NETTOYAGES, OBSERVATION, ETATNET)
        VALUES (seq_nettoyage.NEXTVAL, p_chambre, p_date, p_employe, 1, p_observation, 'PROGRAMMER');
        COMMIT;
        pkg_messages.p_afficher('Nettoyage programme : chambre ' || p_chambre || ' le '
                                || TO_CHAR(p_date,'DD/MM/YYYY HH24:MI') || ' (employe ' || p_employe || ')');
    END p_ajouter;

    -- ---------- ANNULER (annulation LOGIQUE : on change l'etat, on ne supprime pas) ----------
    PROCEDURE p_annuler(p_id NUMBER) IS
        v_etat NETTOYAGE.ETATNET%TYPE;
    BEGIN
        verifier_chef;
        BEGIN
            SELECT ETATNET INTO v_etat FROM NETTOYAGE WHERE IDNETTOYAGE = p_id FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20120, pkg_messages.c_net_inconnu);
        END;
        IF v_etat = 'TERMINER' THEN
            RAISE_APPLICATION_ERROR(-20121, 'Un nettoyage termine ne peut pas etre annule.');
        ELSIF v_etat = 'ANNULER' THEN
            RAISE_APPLICATION_ERROR(-20122, 'Ce nettoyage est deja annule.');
        END IF;

        UPDATE NETTOYAGE SET ETATNET = 'ANNULER' WHERE IDNETTOYAGE = p_id;
        COMMIT;
        pkg_messages.p_afficher('Nettoyage ' || p_id || ' annule (annulation logique).');
    END p_annuler;

    -- ---------- MODIFIER (jour meme seulement) ----------
    PROCEDURE p_modifier(p_id NUMBER, p_nombre NUMBER DEFAULT NULL,
                         p_etat VARCHAR2 DEFAULT NULL, p_observation VARCHAR2 DEFAULT NULL) IS
        v_row  NETTOYAGE%ROWTYPE;
        v_role VARCHAR2(30) := f_role_courant;
    BEGIN
        BEGIN
            SELECT * INTO v_row FROM NETTOYAGE WHERE IDNETTOYAGE = p_id FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20123, pkg_messages.c_net_inconnu);
        END;

        IF v_role = 'FEMME DE CHAMBRE' THEN
            -- elle ne modifie que l'ETAT de SES nettoyages
            IF v_row.IDEMPLOYE <> NVL(f_employe_courant,-1) THEN
                RAISE_APPLICATION_ERROR(-20124, 'Vous ne pouvez modifier que vos propres nettoyages.');
            END IF;
            IF p_nombre IS NOT NULL OR p_observation IS NOT NULL THEN
                RAISE_APPLICATION_ERROR(-20125, 'Vous pouvez seulement modifier l''etat du nettoyage.');
            END IF;
        ELSIF NVL(v_role,'?') NOT IN ('ADMINISTRATEUR','CHEF RECEPTIONNISTE') THEN
            RAISE_APPLICATION_ERROR(-20100, pkg_messages.c_droit_refuse);
        END IF;

        IF v_row.ETATNET = 'ANNULER' THEN
            RAISE_APPLICATION_ERROR(-20126, 'Un nettoyage annule n''est plus modifiable.');
        END IF;

        -- le nombre : date du nettoyage = date systeme
        IF p_nombre IS NOT NULL THEN
            IF TRUNC(v_row.DATE_NETTOYAGE) <> TRUNC(SYSDATE) THEN
                RAISE_APPLICATION_ERROR(-20127, pkg_messages.c_jour_meme);
            END IF;
            IF p_nombre < 1 THEN
                RAISE_APPLICATION_ERROR(-20128, 'Le nombre de nettoyages doit etre >= 1.');
            END IF;
            UPDATE NETTOYAGE SET NOMBRE_NETTOYAGES = p_nombre WHERE IDNETTOYAGE = p_id;
        END IF;

        -- l'etat : l'ordre et la regle du jour meme sont verifies par TRG_NETTOYAGE_ETAT
        IF p_etat IS NOT NULL THEN
            UPDATE NETTOYAGE SET ETATNET = UPPER(p_etat) WHERE IDNETTOYAGE = p_id;
        END IF;

        IF p_observation IS NOT NULL THEN
            UPDATE NETTOYAGE SET OBSERVATION = p_observation WHERE IDNETTOYAGE = p_id;
        END IF;

        COMMIT;
        pkg_messages.p_afficher('Nettoyage ' || p_id || ' modifie.');
    END p_modifier;

    -- ---------- nombre de nettoyages effectues ----------
    FUNCTION f_nb_nettoyages_effectues(p_chambre VARCHAR2 DEFAULT NULL, p_date DATE DEFAULT NULL,
                                       p_employe NUMBER DEFAULT NULL) RETURN NUMBER IS
        v_nb NUMBER;
    BEGIN
        SELECT NVL(SUM(NOMBRE_NETTOYAGES),0) INTO v_nb
        FROM NETTOYAGE
        WHERE ETATNET = 'TERMINER'
          AND (p_chambre IS NULL OR NUMCHAMBRE = p_chambre)
          AND (p_date    IS NULL OR TRUNC(DATE_NETTOYAGE) = TRUNC(p_date))
          AND (p_employe IS NULL OR IDEMPLOYE = p_employe);
        RETURN v_nb;
    END f_nb_nettoyages_effectues;

    -- ---------- CHERCHER (par chambre, date, employe : criteres combinables) ----------
    FUNCTION f_chercher(p_chambre VARCHAR2 DEFAULT NULL, p_date DATE DEFAULT NULL,
                        p_employe NUMBER DEFAULT NULL) RETURN SYS_REFCURSOR IS
        v_rc    SYS_REFCURSOR;
        v_role  VARCHAR2(30) := f_role_courant;
        v_force NUMBER := NULL;
    BEGIN
        IF NVL(v_role,'?') NOT IN ('ADMINISTRATEUR','CHEF RECEPTIONNISTE','FEMME DE CHAMBRE') THEN
            RAISE_APPLICATION_ERROR(-20100, pkg_messages.c_droit_refuse);
        END IF;
        -- une femme de chambre ne voit QUE ses nettoyages
        IF v_role = 'FEMME DE CHAMBRE' THEN
            v_force := NVL(f_employe_courant, -1);
        END IF;

        OPEN v_rc FOR
            SELECT n.IDNETTOYAGE, n.NUMCHAMBRE, n.DATE_NETTOYAGE,
                   e.NOMEMP || ' ' || e.PRENOMEMP AS EMPLOYE,
                   n.NOMBRE_NETTOYAGES, n.ETATNET, n.OBSERVATION
            FROM NETTOYAGE n JOIN EMPLOYE e ON e.IDEMPLOYE = n.IDEMPLOYE
            WHERE (p_chambre IS NULL OR n.NUMCHAMBRE = p_chambre)
              AND (p_date    IS NULL OR TRUNC(n.DATE_NETTOYAGE) = TRUNC(p_date))
              AND (p_employe IS NULL OR n.IDEMPLOYE = p_employe)
              AND (v_force   IS NULL OR n.IDEMPLOYE = v_force)
            ORDER BY n.DATE_NETTOYAGE, n.NUMCHAMBRE;
        RETURN v_rc;
    END f_chercher;

    -- affichage texte du resultat de f_chercher (pratique pour les captures)
    PROCEDURE p_lister(p_chambre VARCHAR2 DEFAULT NULL, p_date DATE DEFAULT NULL,
                       p_employe NUMBER DEFAULT NULL) IS
        v_rc  SYS_REFCURSOR;
        v_id  NUMBER; v_ch VARCHAR2(10); v_d DATE; v_emp VARCHAR2(101);
        v_nb  NUMBER; v_et VARCHAR2(20); v_obs VARCHAR2(255);
        v_n   NUMBER := 0;
    BEGIN
        v_rc := f_chercher(p_chambre, p_date, p_employe);
        LOOP
            FETCH v_rc INTO v_id, v_ch, v_d, v_emp, v_nb, v_et, v_obs;
            EXIT WHEN v_rc%NOTFOUND;
            v_n := v_n + 1;
            DBMS_OUTPUT.PUT_LINE('#' || v_id || ' | chambre ' || v_ch || ' | '
                || TO_CHAR(v_d,'DD/MM/YYYY HH24:MI') || ' | ' || v_emp || ' | x' || v_nb
                || ' | ' || v_et || ' | ' || NVL(v_obs,'-'));
        END LOOP;
        CLOSE v_rc;
        IF v_n = 0 THEN
            DBMS_OUTPUT.PUT_LINE('Aucun nettoyage trouve.');
        END IF;
    END p_lister;

    -- regle du sujet : chaque chambre doit etre nettoyee au moins une fois par jour
    PROCEDURE p_chambres_non_nettoyees(p_date DATE DEFAULT NULL) IS
        v_jour DATE := TRUNC(NVL(p_date, SYSDATE));
        v_n    NUMBER := 0;
    BEGIN
        FOR r IN (SELECT c.NUMCHAMBRE FROM CHAMBRE c
                  WHERE c.STATUT <> 'MAINTENANCE'
                    AND NOT EXISTS (SELECT 1 FROM NETTOYAGE n
                                    WHERE n.NUMCHAMBRE = c.NUMCHAMBRE
                                      AND TRUNC(n.DATE_NETTOYAGE) = v_jour
                                      AND n.ETATNET <> 'ANNULER')
                  ORDER BY c.NUMCHAMBRE) LOOP
            DBMS_OUTPUT.PUT_LINE('Chambre sans nettoyage le ' || TO_CHAR(v_jour,'DD/MM/YYYY') || ' : ' || r.NUMCHAMBRE);
            v_n := v_n + 1;
        END LOOP;
        IF v_n = 0 THEN
            DBMS_OUTPUT.PUT_LINE('Toutes les chambres ont un nettoyage ce jour-la.');
        END IF;
    END p_chambres_non_nettoyees;

END pkg_nettoyage;
/

SELECT NAME, TYPE, LINE, TEXT FROM USER_ERRORS WHERE NAME = 'PKG_NETTOYAGE';
