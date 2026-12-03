
-- Create the JSON collection table for storing PDF document chunks
CREATE JSON COLLECTION TABLE IF NOT EXISTS PDF_DOC_CHUNKS;
CREATE UNIQUE INDEX IF NOT EXISTS PDF_CHUNKS_ID_UQ
ON PDF_DOC_CHUNKS (
    JSON_VALUE(DATA, '$.chunk_id' RETURNING VARCHAR2(64))
);
-- Create the configuration table for storing RAG settings
CREATE TABLE IF NOT EXISTS PDF_RAG_CONFIG (
    ID       NUMBER PRIMARY KEY CHECK (ID = 1),
    SETTINGS JSON NOT NULL
);

-- Insert default configuration settings if the table is empty

INSERT INTO PDF_RAG_CONFIG (ID, SETTINGS)
SELECT 1, JSON('{
    "provider": "ollama",
    "model": "nomic-embed-text:v1.5",
    "dimensions": 768,
    "document_prefix": "search_document: ",
    "query_prefix": "search_query: ",
    "chunk_size": 800,
    "chunk_overlap": 120,
    "splitter": "recursive-character-v1",
    "distance": "COSINE"
}')
FROM dual
WHERE NOT EXISTS (
    SELECT 1 FROM PDF_RAG_CONFIG WHERE ID = 1
);

-- CREATE the runtime settings table for storing RAG runtime parameters
-- Replace ollama_base_url with the actual URL of your Ollama host
-- For racle running on Podman, the Ollama host URL is typically http://host.containers.internal:11434

CREATE TABLE IF NOT EXISTS PDF_RAG_RUNTIME (
    ID       NUMBER PRIMARY KEY CHECK (ID = 1),
    SETTINGS JSON NOT NULL
);
INSERT INTO PDF_RAG_RUNTIME (ID, SETTINGS)
SELECT 1, JSON('{
    "ollama_base_url": "http://host.containers.internal:11434",
    "answer_model": "gemma3:4b",
    "top_k": 5,
    "max_distance": 0.65,
    "timeout_seconds": 300
}')
FROM dual
WHERE NOT EXISTS (
    SELECT 1 FROM PDF_RAG_RUNTIME WHERE ID = 1
);
-- staging table for storing PDF document chunks before they are processed and inserted into the main collection table
CREATE TABLE IF NOT EXISTS PDF_CHUNKS_STAGE (
    DATA JSON NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS PDF_CHUNKS_STAGE_ID_UQ
ON PDF_CHUNKS_STAGE (
    JSON_VALUE(DATA, '$.chunk_id' RETURNING VARCHAR2(64))
);
COMMIT;
