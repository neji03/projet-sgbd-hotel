/* =====================================================================
   09_TESTS_PACKAGES.SQL : un test par regle, cas qui marche + cas qui echoue
   A lancer en F5 (HOTEL, donc profil ADMINISTRATEUR). Une capture par bloc.
   Les erreurs attendues sont attrapees et affichees : le script ne s'arrete pas.
   ===================================================================== */
SET SERVEROUTPUT ON;

/* ================= RESERVATIONS ================= */

PROMPT === R1. Chercher : reservations du client 4 ===
BEGIN pkg_reservation.p_lister(p_idclt => 4); END;
/

PROMPT === R2. Chercher : chambre 103 OU date d'aujourd'hui ===
BEGIN pkg_reservation.p_lister(p_chambre => '103', p_date => TRUNC(SYSDATE), p_operateur => 'OU'); END;
/

PROMPT === R3. Ajout VALIDE (client 1, chambre 101, 3 nuits, acompte 50) ===
DECLARE v_num NUMBER;
BEGIN
  pkg_reservation.p_ajouter(1, '101', 1, TRUNC(SYSDATE)+20, TRUNC(SYSDATE)+23, 50, v_num);
  DBMS_OUTPUT.PUT_LINE('Numero attribue : ' || v_num);
END;
/

PROMPT === R4. ECHEC : capacite depassee (2 personnes dans une chambre simple) ===
DECLARE v_num NUMBER;
BEGIN pkg_reservation.p_ajouter(2, '102', 2, TRUNC(SYSDATE)+30, TRUNC(SYSDATE)+32, 20, v_num);
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('ERREUR : ' || SQLERRM);
END;
/

PROMPT === R5. ECHEC : chambre 103 deja reservee a ces dates ===
DECLARE v_num NUMBER;
BEGIN pkg_reservation.p_ajouter(2, '103', 2, TRUNC(SYSDATE)+6, TRUNC(SYSDATE)+8, 20, v_num);
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('ERREUR : ' || SQLERRM);
END;
/

PROMPT === R6. ECHEC : date d'arrivee dans le passe ===
DECLARE v_num NUMBER;
BEGIN pkg_reservation.p_ajouter(2, '105', 2, TRUNC(SYSDATE)-3, TRUNC(SYSDATE)+1, 20, v_num);
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('ERREUR : ' || SQLERRM);
END;
/

PROMPT === R7. ECHEC : aucune nuitee ===
DECLARE v_num NUMBER;
BEGIN pkg_reservation.p_ajouter(2, '105', 2, TRUNC(SYSDATE)+9, TRUNC(SYSDATE)+9, 20, v_num);
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('ERREUR : ' || SQLERRM);
END;
/

PROMPT === R8. Modification des dates de la reservation creee en R3 (+1 jour) ===
DECLARE v_num NUMBER;
BEGIN
  SELECT MAX(NUMRESERV) INTO v_num FROM RESERVATION WHERE NUMCHAMBRE = '101' AND STATUT = 'CONFIRMEE';
  pkg_reservation.p_modifier_dates(v_num, TRUNC(SYSDATE)+21, TRUNC(SYSDATE)+24);
END;
/
-- l'historique a ete ecrit par le trigger :
SELECT IDMVT, NUMRESERV, TYPE_MVT, DATE_DEB AS ANCIENNE_ARRIVEE, DATE_FIN AS ANCIEN_DEPART
FROM MOUVEMENTS_RESERVATION WHERE TYPE_MVT = 'MODIFICATION' ORDER BY IDMVT DESC FETCH FIRST 3 ROWS ONLY;

PROMPT === R9. Paiement du solde de la reservation creee en R3 ===
DECLARE v_num NUMBER;
BEGIN
  SELECT MAX(NUMRESERV) INTO v_num FROM RESERVATION WHERE NUMCHAMBRE = '101' AND STATUT = 'CONFIRMEE';
  pkg_reservation.p_enregistrer_paiement(v_num, 100);
END;
/

PROMPT === R10. Annulation manuelle (chef/admin) de cette reservation ===
DECLARE v_num NUMBER;
BEGIN
  SELECT MAX(NUMRESERV) INTO v_num FROM RESERVATION WHERE NUMCHAMBRE = '101' AND STATUT = 'CONFIRMEE';
  pkg_reservation.p_annuler(v_num);
END;
/
SELECT IDMVT, NUMRESERV, TYPE_MVT FROM MOUVEMENTS_RESERVATION WHERE TYPE_MVT = 'ANNULATION' ORDER BY IDMVT DESC FETCH FIRST 2 ROWS ONLY;

PROMPT === R11. ECHEC : annuler un sejour deja commence (reservation 1004) ===
BEGIN pkg_reservation.p_annuler(1004);
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('ERREUR : ' || SQLERRM);
END;
/

PROMPT === R12. Annulation AUTOMATIQUE : arrivee aujourd'hui, acompte 0 ===
DECLARE v_num NUMBER;
BEGIN pkg_reservation.p_ajouter(9, '101', 1, TRUNC(SYSDATE), TRUNC(SYSDATE)+1, 0, v_num); END;
/
SELECT NUMCHAMBRE, STATUT FROM CHAMBRE WHERE NUMCHAMBRE = '101';   -- OCCUPEE (trigger)
BEGIN pkg_reservation.p_annuler_non_payees; END;
/
SELECT NUMCHAMBRE, STATUT FROM CHAMBRE WHERE NUMCHAMBRE = '101';   -- redevenue DISPONIBLE (trigger)

PROMPT === R13. Fin de sejour : reservation 1005 (chambre 104) ===
SELECT NUMCHAMBRE, STATUT FROM CHAMBRE WHERE NUMCHAMBRE = '104';
BEGIN pkg_reservation.p_terminer(1005); END;
/
SELECT NUMCHAMBRE, STATUT FROM CHAMBRE WHERE NUMCHAMBRE = '104';   -- DISPONIBLE

PROMPT === R14. Rappels des arrivees des 3 prochains jours ===
BEGIN pkg_reservation.p_rappel_arrivees(3); END;
/

/* ================= NETTOYAGES ================= */

PROMPT === N1. Chercher : nettoyages d'aujourd'hui ===
BEGIN pkg_nettoyage.p_lister(p_date => TRUNC(SYSDATE)); END;
/

PROMPT === N2. Affectation VALIDE (chambre 101, demain 15h, employee 14) ===
BEGIN pkg_nettoyage.p_ajouter('101', TRUNC(SYSDATE)+1+15/24, 14); END;
/

PROMPT === N3. ECHEC : l'employe 3 est un chef, pas une femme de chambre ===
BEGIN pkg_nettoyage.p_ajouter('102', TRUNC(SYSDATE)+1+9/24, 3);
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('ERREUR : ' || SQLERRM);
END;
/

PROMPT === N4. ECHEC : 2e nettoyage de la meme chambre le meme jour SANS observation (trigger) ===
BEGIN pkg_nettoyage.p_ajouter('106', TRUNC(SYSDATE)+10/24, 13);
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('ERREUR : ' || SQLERRM);
END;
/

PROMPT === N5. Meme cas AVEC observation : accepte ===
BEGIN pkg_nettoyage.p_ajouter('106', TRUNC(SYSDATE)+10/24, 13, 'Nettoyage demande par le client'); END;
/

PROMPT === N6. Limite des 5 chambres par demi-journee (employee 13, ce matin) ===
BEGIN pkg_nettoyage.p_ajouter('101', TRUNC(SYSDATE)+9/24, 13); END;
/
BEGIN pkg_nettoyage.p_ajouter('103', TRUNC(SYSDATE)+9/24, 13); END;
/
BEGIN pkg_nettoyage.p_ajouter('104', TRUNC(SYSDATE)+9/24, 13);   -- 6e chambre : refuse
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('ERREUR : ' || SQLERRM);
END;
/
SELECT pkg_nettoyage.f_nb_chambres_demi_journee(13, TRUNC(SYSDATE)+9/24) AS CHAMBRES_MATIN_EMP13 FROM DUAL;

PROMPT === N7. Modification : nettoyage EN COURS de la chambre 102 -> TERMINER, nombre = 2 ===
DECLARE v_id NUMBER;
BEGIN
  SELECT IDNETTOYAGE INTO v_id FROM NETTOYAGE
  WHERE NUMCHAMBRE = '102' AND ETATNET = 'ENCOURS' AND TRUNC(DATE_NETTOYAGE) = TRUNC(SYSDATE);
  pkg_nettoyage.p_modifier(v_id, p_nombre => 2, p_etat => 'TERMINER');
END;
/

PROMPT === N8. ECHEC : revenir en arriere (TERMINER -> PROGRAMMER) ===
DECLARE v_id NUMBER;
BEGIN
  SELECT IDNETTOYAGE INTO v_id FROM NETTOYAGE
  WHERE NUMCHAMBRE = '102' AND ETATNET = 'TERMINER' AND TRUNC(DATE_NETTOYAGE) = TRUNC(SYSDATE);
  pkg_nettoyage.p_modifier(v_id, p_etat => 'PROGRAMMER');
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('ERREUR : ' || SQLERRM);
END;
/

PROMPT === N9. ECHEC : modifier le nombre d'un nettoyage prevu DEMAIN (pas le jour meme) ===
DECLARE v_id NUMBER;
BEGIN
  SELECT MIN(IDNETTOYAGE) INTO v_id FROM NETTOYAGE WHERE TRUNC(DATE_NETTOYAGE) = TRUNC(SYSDATE)+1 AND ETATNET = 'PROGRAMMER';
  pkg_nettoyage.p_modifier(v_id, p_nombre => 3);
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('ERREUR : ' || SQLERRM);
END;
/

PROMPT === N10. Annulation logique d'un nettoyage prevu ===
DECLARE v_id NUMBER;
BEGIN
  SELECT MIN(IDNETTOYAGE) INTO v_id FROM NETTOYAGE WHERE TRUNC(DATE_NETTOYAGE) = TRUNC(SYSDATE)+1 AND ETATNET = 'PROGRAMMER';
  pkg_nettoyage.p_annuler(v_id);
END;
/
SELECT IDNETTOYAGE, NUMCHAMBRE, ETATNET FROM NETTOYAGE WHERE ETATNET = 'ANNULER' ORDER BY IDNETTOYAGE;

PROMPT === N11. Nombre de nettoyages effectues + chambres sans nettoyage aujourd'hui ===
SELECT pkg_nettoyage.f_nb_nettoyages_effectues()                       AS TOTAL_EFFECTUES,
       pkg_nettoyage.f_nb_nettoyages_effectues(p_date => TRUNC(SYSDATE)) AS AUJOURDHUI
FROM DUAL;
BEGIN pkg_nettoyage.p_chambres_non_nettoyees; END;
/
