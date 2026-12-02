-- Run as the application user AFTER embeddings and DBA vector-memory sizing.
-- The index CREATE is one-time; if it already exists, skip that statement.
SET DEFINE ON
SET VERIFY OFF
SET SERVEROUTPUT ON
SET SQLFORMAT default
SET LINESIZE 160
SET PAGESIZE 100
SET LONG 100000

SELECT COUNT(*) AS chunks,
       COUNT(VECTOR_DIMENSION_COUNT(
         JSON_VALUE(DATA,'$.embedding' RETURNING VECTOR(768,FLOAT32))
       )) AS vectors,
       ROUND(1.3 * COUNT(VECTOR_DIMENSION_COUNT(
         JSON_VALUE(DATA,'$.embedding' RETURNING VECTOR(768,FLOAT32))
       )) * 768 * 4 / POWER(1024,2),2) AS estimated_index_mib

FROM PDF_DOC_CHUNKS;

/*
CHUNKS    VECTORS    ESTIMATED_INDEX_MIB 
_________ __________ ______________________ 
     5556       5556                  21.16
*/

SET SERVEROUTPUT ON
DECLARE response CLOB;
BEGIN
  DBMS_VECTOR.INDEX_VECTOR_MEMORY_ADVISOR(
    INDEX_TYPE => 'HNSW', NUM_VECTORS => 5556,
    DIM_COUNT => 768, DIM_TYPE => 'FLOAT32',
    PARAMETER_JSON => '{"accuracy":95}', RESPONSE_JSON => response
  );
  DBMS_OUTPUT.PUT_LINE(DBMS_LOB.SUBSTR(response,32767,1));
END;
/