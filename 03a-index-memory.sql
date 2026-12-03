-- Run as the application user after embeddings, BEFORE creating the index.
-- Review the estimate and available vector memory with a DBA.
SET DEFINE ON
SET VERIFY OFF
SET SERVEROUTPUT ON
SET SQLFORMAT default
SET LINESIZE 160
SET PAGESIZE 100
SET LONG 100000
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK
--   estimate the memory required for the HNSW index based on the number of vectors and their dimensions.
SELECT COUNT(*) AS chunks,
       COUNT(VECTOR_DIMENSION_COUNT(
         JSON_VALUE(DATA,'$.embedding' RETURNING VECTOR(768,FLOAT32))
       )) AS vectors,
       ROUND(1.3 * COUNT(VECTOR_DIMENSION_COUNT(
         JSON_VALUE(DATA,'$.embedding' RETURNING VECTOR(768,FLOAT32))
       )) * 768 * 4 / POWER(1024,2),2) AS estimated_index_mib
FROM PDF_DOC_CHUNKS;


-- vector memory advisor for HNSW index
SET SERVEROUTPUT ON
DECLARE
  response CLOB;
  vector_count NUMBER;
BEGIN
  SELECT COUNT(VECTOR_DIMENSION_COUNT(
      JSON_VALUE(DATA,'$.embedding' RETURNING VECTOR(768,FLOAT32))
  )) INTO vector_count FROM PDF_DOC_CHUNKS;
  IF vector_count=0 THEN
    RAISE_APPLICATION_ERROR(-20001,'Generate embeddings before estimating index memory.');
  END IF;
  DBMS_VECTOR.INDEX_VECTOR_MEMORY_ADVISOR(
    INDEX_TYPE => 'HNSW', NUM_VECTORS => vector_count,
    DIM_COUNT => 768, DIM_TYPE => 'FLOAT32',
    PARAMETER_JSON => '{"accuracy":95}', RESPONSE_JSON => response
  );
  DBMS_OUTPUT.PUT_LINE(DBMS_LOB.SUBSTR(response,32767,1));
END;
/
