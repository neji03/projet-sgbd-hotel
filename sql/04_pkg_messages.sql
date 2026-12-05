/* =====================================================================
   04_PKG_MESSAGES.SQL  (a lancer en HOTEL, apres 03_triggers.sql)
   Contient :
     1. deux petites fonctions "outils" : qui est connecte ? quel role ?
     2. le package des messages (textes d'erreur + notifications client)
   ===================================================================== */

/* ---------- 1. Qui est connecte ? ----------
   Le login de la table UTILISATEUR = le nom d'utilisateur Oracle (option a).
   HOTEL (proprietaire du schema) est traite comme ADMINISTRATEUR : ca permet
   de tester les packages sans creer de compte. */
CREATE OR REPLACE FUNCTION f_role_courant RETURN VARCHAR2 IS
    v_user VARCHAR2(128) := UPPER(SYS_CONTEXT('USERENV','SESSION_USER'));
    v_role UTILISATEUR.ROLE%TYPE;
BEGIN
    IF v_user = 'HOTEL' THEN
        RETURN 'ADMINISTRATEUR';
    END IF;
    SELECT ROLE INTO v_role FROM UTILISATEUR WHERE UPPER(LOGIN) = v_user;
    RETURN v_role;
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN NULL;
END f_role_courant;
/

CREATE OR REPLACE FUNCTION f_employe_courant RETURN NUMBER IS
    v_id UTILISATEUR.IDEMPLOYE%TYPE;
BEGIN
    SELECT IDEMPLOYE INTO v_id FROM UTILISATEUR
    WHERE UPPER(LOGIN) = UPPER(SYS_CONTEXT('USERENV','SESSION_USER'));
    RETURN v_id;
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN NULL;
END f_employe_courant;
/

/* ---------- 2. PACKAGE PKG_MESSAGES : specification ---------- */
CREATE OR REPLACE PACKAGE pkg_messages AS
    -- erreurs generales
    c_droit_refuse        CONSTANT VARCHAR2(200) := 'Action non autorisee pour votre profil.';
    c_hors_horaires       CONSTANT VARCHAR2(200) := 'Action possible uniquement pendant les heures de travail (08h-20h).';
    -- reservations
    c_client_inconnu      CONSTANT VARCHAR2(200) := 'Client inconnu.';
    c_chambre_inconnue    CONSTANT VARCHAR2(200) := 'Chambre inconnue.';
    c_chambre_indispo     CONSTANT VARCHAR2(200) := 'Chambre indisponible pour cette periode (deja reservee ou en maintenance).';
    c_capacite_depassee   CONSTANT VARCHAR2(200) := 'Le nombre de personnes depasse la capacite de la chambre.';
    c_une_nuitee          CONSTANT VARCHAR2(200) := 'Une reservation doit comporter au moins une nuitee.';
    c_arrivee_passee      CONSTANT VARCHAR2(200) := 'La date d''arrivee doit etre aujourd''hui ou dans le futur.';
    c_resa_inconnue       CONSTANT VARCHAR2(200) := 'Reservation inconnue.';
    c_resa_non_confirmee  CONSTANT VARCHAR2(200) := 'Cette operation exige une reservation CONFIRMEE.';
    c_annul_impossible    CONSTANT VARCHAR2(200) := 'Annulation manuelle impossible : le sejour commence aujourd''hui ou a deja commence.';
    -- nettoyages
    c_net_inconnu         CONSTANT VARCHAR2(200) := 'Nettoyage inconnu.';
    c_emp_invalide        CONSTANT VARCHAR2(200) := 'L''employe doit etre une femme de chambre en service (ACTIF).';
    c_max_chambres        CONSTANT VARCHAR2(200) := 'Maximum 5 chambres par employe et par demi-journee.';
    c_jour_meme           CONSTANT VARCHAR2(200) := 'Modification possible uniquement le jour du nettoyage.';

    PROCEDURE p_afficher(p_message VARCHAR2);
    PROCEDURE p_notifier(p_idclt NUMBER, p_texte VARCHAR2);
    FUNCTION  f_msg_confirmation(p_numreserv NUMBER) RETURN VARCHAR2;
    FUNCTION  f_msg_rappel(p_numreserv NUMBER) RETURN VARCHAR2;
    FUNCTION  f_msg_annulation(p_numreserv NUMBER, p_motif VARCHAR2 DEFAULT 'MANUELLE') RETURN VARCHAR2;
END pkg_messages;
/

/* ---------- PACKAGE PKG_MESSAGES : corps ---------- */
CREATE OR REPLACE PACKAGE BODY pkg_messages AS

    PROCEDURE p_afficher(p_message VARCHAR2) IS
    BEGIN
        DBMS_OUTPUT.PUT_LINE('------------------------------------------------------------');
        DBMS_OUTPUT.PUT_LINE(p_message);
        DBMS_OUTPUT.PUT_LINE('------------------------------------------------------------');
    END p_afficher;

    -- "Envoi" de la notification : simulee par un affichage (pas de serveur mail)
    PROCEDURE p_notifier(p_idclt NUMBER, p_texte VARCHAR2) IS
        v_nom   VARCHAR2(101);
        v_email CLIENT.EMAILCLT%TYPE;
        v_tel   CLIENT.TELCLT%TYPE;
    BEGIN
        SELECT TRIM(NOMCLT || ' ' || PRENOMCLT), EMAILCLT, TELCLT
        INTO v_nom, v_email, v_tel
        FROM CLIENT WHERE IDCLT = p_idclt;

        p_afficher('NOTIFICATION pour ' || v_nom
                   || ' (email : ' || NVL(v_email,'-') || ', tel : ' || NVL(v_tel,'-') || ')'
                   || CHR(10) || p_texte);
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            p_afficher('Notification impossible : ' || c_client_inconnu);
    END p_notifier;

    FUNCTION f_msg_confirmation(p_numreserv NUMBER) RETURN VARCHAR2 IS
        v_nom RESERVATION.NUMCHAMBRE%TYPE;
        v_cli VARCHAR2(101); v_ch RESERVATION.NUMCHAMBRE%TYPE;
        v_a RESERVATION.DATE_ARRIVEE%TYPE; v_d RESERVATION.DATE_DEPART%TYPE;
        v_tot RESERVATION.MONTANT_TOTAL%TYPE; v_ac RESERVATION.MONTANT_RESERV%TYPE;
    BEGIN
        SELECT TRIM(c.NOMCLT || ' ' || c.PRENOMCLT), r.NUMCHAMBRE, r.DATE_ARRIVEE,
               r.DATE_DEPART, r.MONTANT_TOTAL, r.MONTANT_RESERV
        INTO v_cli, v_ch, v_a, v_d, v_tot, v_ac
        FROM RESERVATION r JOIN CLIENT c ON c.IDCLT = r.IDCLT
        WHERE r.NUMRESERV = p_numreserv;

        RETURN 'Bonjour ' || v_cli || ', votre reservation No ' || p_numreserv
            || ' est enregistree : chambre ' || v_ch
            || ' du ' || TO_CHAR(v_a,'DD/MM/YYYY') || ' au ' || TO_CHAR(v_d,'DD/MM/YYYY')
            || '. Total : ' || v_tot || ' DT, acompte verse : ' || v_ac || ' DT.'
            || CASE WHEN v_ac = 0
                    THEN ' Acompte a regler avant l''arrivee, sinon la reservation sera annulee.'
                    ELSE '' END;
    END f_msg_confirmation;

    FUNCTION f_msg_rappel(p_numreserv NUMBER) RETURN VARCHAR2 IS
        v_cli VARCHAR2(101); v_ch RESERVATION.NUMCHAMBRE%TYPE; v_a RESERVATION.DATE_ARRIVEE%TYPE;
    BEGIN
        SELECT TRIM(c.NOMCLT || ' ' || c.PRENOMCLT), r.NUMCHAMBRE, r.DATE_ARRIVEE
        INTO v_cli, v_ch, v_a
        FROM RESERVATION r JOIN CLIENT c ON c.IDCLT = r.IDCLT
        WHERE r.NUMRESERV = p_numreserv;

        RETURN 'Rappel : ' || v_cli || ', nous vous attendons le ' || TO_CHAR(v_a,'DD/MM/YYYY')
            || ' (chambre ' || v_ch || ', reservation No ' || p_numreserv || ').';
    END f_msg_rappel;

    FUNCTION f_msg_annulation(p_numreserv NUMBER, p_motif VARCHAR2 DEFAULT 'MANUELLE') RETURN VARCHAR2 IS
        v_cli VARCHAR2(101);
    BEGIN
        SELECT TRIM(c.NOMCLT || ' ' || c.PRENOMCLT) INTO v_cli
        FROM RESERVATION r JOIN CLIENT c ON c.IDCLT = r.IDCLT
        WHERE r.NUMRESERV = p_numreserv;

        RETURN 'Bonjour ' || v_cli || ', votre reservation No ' || p_numreserv || ' est annulee'
            || CASE WHEN p_motif = 'AUTO'
                    THEN ' automatiquement : aucun paiement recu le jour d''arrivee.'
                    ELSE ' a votre demande.' END;
    END f_msg_annulation;

END pkg_messages;
/

-- Verification : doit afficher 0 ligne
SELECT NAME, TYPE, LINE, TEXT FROM USER_ERRORS WHERE NAME IN ('PKG_MESSAGES','F_ROLE_COURANT','F_EMPLOYE_COURANT');
