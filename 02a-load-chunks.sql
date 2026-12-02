-- Run as JSON_VECTOR_PDF user AFTER copying "chunks.ndjson" to the database server.
-- Replaces ONLY staging. PDF_DOC_CHUNKS is preserved.

DECLARE
  f UTL_FILE.FILE_TYPE; line VARCHAR2(32767); n NUMBER:=0;
BEGIN
  SAVEPOINT chunks_load;
  DELETE FROM PDF_CHUNKS_STAGE;
  f:=UTL_FILE.FOPEN('PDF_IMPORT','chunks.ndjson','r',32767);
  LOOP
    BEGIN UTL_FILE.GET_LINE(f,line); EXCEPTION WHEN NO_DATA_FOUND THEN EXIT; END;
    IF TRIM(line) IS NOT NULL THEN
      INSERT INTO PDF_CHUNKS_STAGE(DATA) VALUES(JSON(line)); n:=n+1;
    END IF;
  END LOOP;
  UTL_FILE.FCLOSE(f);
  IF n=0 THEN RAISE_APPLICATION_ERROR(-20001,'No chunks found in the file.'); END IF;
  DBMS_OUTPUT.PUT_LINE('Chunks staged : '||n);
EXCEPTION WHEN OTHERS THEN
  IF UTL_FILE.IS_OPEN(f) THEN UTL_FILE.FCLOSE(f); END IF;
  ROLLBACK TO chunks_load; RAISE;
END;
/
COMMIT;
-- check how many chunks were staged.
SELECT COUNT(*) AS staged_chunks 
  FROM PDF_CHUNKS_STAGE;
