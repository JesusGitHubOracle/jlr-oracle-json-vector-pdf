-- Run after reviewing memory estimates and ensuring adequate vector memory.

CREATE VECTOR INDEX PDF_CHUNKS_HNSW_IDX ON PDF_DOC_CHUNKS (
  JSON_VALUE(DATA,'$.embedding'
             RETURNING VECTOR(768,FLOAT32))
)
ORGANIZATION INMEMORY NEIGHBOR GRAPH
DISTANCE COSINE WITH TARGET ACCURACY 95 ONLINE;

-- check the index and its parameters.
SELECT index_name,
       index_type,
       index_subtype,
       status
FROM user_indexes
WHERE index_name = 'PDF_CHUNKS_HNSW_IDX';

/*
INDEX_NAME             INDEX_TYPE               INDEX_SUBTYPE                   STATUS    
______________________ ________________________ _______________________________ _________ 
PDF_CHUNKS_HNSW_IDX    FUNCTION-BASED VECTOR    INMEMORY_NEIGHBOR_GRAPH_HNSW

*/

VARIABLE query_vector_json CLOB
BEGIN
  SELECT VECTOR_SERIALIZE(
    JSON_VALUE(DATA,'$.embedding' RETURNING VECTOR(768,FLOAT32)) RETURNING CLOB)
  INTO :query_vector_json FROM PDF_DOC_CHUNKS WHERE ROWNUM=1;
END;
/

EXPLAIN PLAN FOR
SELECT JSON_VALUE(DATA,'$.title') AS title FROM PDF_DOC_CHUNKS
ORDER BY VECTOR_DISTANCE(
  JSON_VALUE(DATA,'$.embedding' RETURNING VECTOR(768,FLOAT32)),
  TO_VECTOR(:query_vector_json,768,FLOAT32),COSINE)
FETCH APPROX FIRST 5 ROWS ONLY WITH TARGET ACCURACY 95;
SELECT plan_table_output FROM 
    TABLE(DBMS_XPLAN.DISPLAY(NULL,NULL,'BASIC'));

/*
-------------------------------------------------------------    
| Id  | Operation                      | Name                |    
--------------------------------------------------------------    
|   0 | SELECT STATEMENT               |                     |    
|   1 |  COUNT STOPKEY                 |                     |    
|   2 |   VIEW                         |                     |    
|   3 |    SORT ORDER BY STOPKEY       |                     |    
|   4 |     TABLE ACCESS BY INDEX ROWID| PDF_DOC_CHUNKS      |    
|   5 |      VECTOR INDEX HNSW SCAN    | PDF_CHUNKS_HNSW_IDX |    
--------------------------------------------------------------
*/
