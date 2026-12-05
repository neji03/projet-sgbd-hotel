/* 99_RESET.SQL : supprime TOUS les objets du schema courant (a lancer en HOTEL)
   Ensuite : 01_schema -> 02_donnees -> 03_triggers -> ... dans l'ordre. */
BEGIN
  FOR o IN (SELECT object_name, object_type FROM user_objects
            WHERE object_type IN ('TRIGGER','VIEW','PACKAGE','PROCEDURE','FUNCTION','SEQUENCE')) LOOP
    BEGIN
      EXECUTE IMMEDIATE 'DROP ' || o.object_type || ' "' || o.object_name || '"';
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
  END LOOP;
  FOR t IN (SELECT table_name FROM user_tables) LOOP
    EXECUTE IMMEDIATE 'DROP TABLE "' || t.table_name || '" CASCADE CONSTRAINTS PURGE';
  END LOOP;
END;
/
SELECT object_type, COUNT(*) FROM user_objects GROUP BY object_type;
