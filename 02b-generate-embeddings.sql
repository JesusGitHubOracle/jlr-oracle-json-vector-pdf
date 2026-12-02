-- All settings are read from Oracle; no client CLOB binds are used by the INSERT.
-- Run the WHOLE file in one SQLcl session so HTTP connection reuse applies.


-- Enable HTTP connection reuse for the session. 
SET SERVEROUTPUT ON
BEGIN
    UTL_HTTP.SET_DETAILED_EXCP_SUPPORT(TRUE);
    UTL_HTTP.SET_PERSISTENT_CONN_SUPPORT(TRUE, 4);
END;
/

-- generate embeddings for the staged PDF chunks and store them in the JSON collection table.
INSERT INTO PDF_DOC_CHUNKS (DATA)
SELECT JSON_TRANSFORM(
    s.DATA,
    SET '$.embedding' = JSON(
        VECTOR_SERIALIZE(
            DBMS_VECTOR.UTL_TO_EMBEDDING(
                TO_CLOB(
                    JSON_VALUE(c.SETTINGS, '$.document_prefix')
                ) || JSON_VALUE(s.DATA, '$.text' RETURNING CLOB),
                JSON_OBJECT(
                    'provider' VALUE 'ollama',
                    'host' VALUE 'local',
                    'url' VALUE
                        RTRIM(JSON_VALUE(r.SETTINGS, '$.ollama_base_url'), '/')
                        || '/api/embeddings',
                    'model' VALUE JSON_VALUE(c.SETTINGS, '$.model'),
                    'transfer_timeout' VALUE
                        JSON_VALUE(r.SETTINGS, '$.timeout_seconds'
                                   RETURNING NUMBER)
                    RETURNING JSON
                )
            )
            RETURNING CLOB
        )
    )
)
FROM PDF_CHUNKS_STAGE s
CROSS JOIN PDF_RAG_CONFIG c
CROSS JOIN PDF_RAG_RUNTIME r
WHERE c.ID = 1
  AND r.ID = 1
  AND NOT EXISTS (
      SELECT 1
      FROM PDF_DOC_CHUNKS t
      WHERE JSON_VALUE(t.DATA, '$.chunk_id') =
            JSON_VALUE(s.DATA, '$.chunk_id')
  );

COMMIT;