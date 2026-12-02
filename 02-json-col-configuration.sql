-- Run as the application user, JSON_VECTOR_PDF, in the target PDB, before loading or embedding chunks.
-- Python download/preparation is independent of these tables.
-- Existing rows/settings are preserved. Setup is intended for a fresh demo schema.
SET DEFINE ON
SET VERIFY OFF
SET LONG 1000000
 

-- create the JSON collection table to store the PDF chunks and their embeddings.

CREATE JSON COLLECTION TABLE IF NOT EXISTS PDF_DOC_CHUNKS;

CREATE UNIQUE INDEX IF NOT EXISTS PDF_CHUNKS_ID_UQ ON PDF_DOC_CHUNKS (
  JSON_VALUE(DATA,'$.chunk_id' RETURNING VARCHAR2(64))
);

-- Create the configuration table to store the embedding and RAG settings.
-- The ID is always 1, and the JSON column contains the settings.
CREATE TABLE IF NOT EXISTS PDF_RAG_CONFIG (
  ID NUMBER PRIMARY KEY CHECK(ID=1), SETTINGS JSON NOT NULL
);

-- populate embedding settings,  replace "ollama_base_url" with the actual host and port if different.

INSERT INTO PDF_RAG_RUNTIME (ID, SETTINGS)
SELECT 1, JSON('{
    "ollama_base_url": "http://ollama-host.example.com:11434",
    "answer_model": "gemma3:4b",
    "top_k": 5,
    "max_distance": 0.65,
    "timeout_seconds": 300
}')
FROM dual
WHERE NOT EXISTS (
    SELECT 1 FROM PDF_RAG_RUNTIME WHERE ID = 1
);


CREATE UNIQUE INDEX IF NOT EXISTS PDF_CHUNKS_STAGE_ID_UQ ON PDF_CHUNKS_STAGE (
  JSON_VALUE(DATA,'$.chunk_id' RETURNING VARCHAR2(64))
);
COMMIT;
-- check embedding settings and runtime configuration.
SELECT JSON_SERIALIZE(SETTINGS RETURNING CLOB PRETTY) AS embedding_profile 
    FROM PDF_RAG_CONFIG WHERE ID=1;
SELECT JSON_SERIALIZE(SETTINGS RETURNING CLOB PRETTY) AS runtime_settings
     FROM PDF_RAG_RUNTIME WHERE ID=1;
