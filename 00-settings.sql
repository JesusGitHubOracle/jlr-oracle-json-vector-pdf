-- Edit before database setup. Python preparation reads preparation.json instead.
-- Use simple Oracle identifiers and paths without SQL quote characters.
DEFINE app_user = JSON_VECTOR_PDF
DEFINE target_pdb = FREEPDB1
DEFINE app_tablespace = USERS
DEFINE import_directory = PDF_IMPORT
DEFINE import_path = /home/oracle/pdf_files
DEFINE import_filename = chunks.ndjson
-- Same Linux host: 127.0.0.1. Oracle in Podman on the Mac: host.containers.internal.
-- Otherwise use the private hostname/IP reachable from the database server.
DEFINE ollama_host = host.containers.internal
DEFINE ollama_port = 11434
-- Defaults match preparation.json. SQL vector expressions in this demo use 768 dimensions.
DEFINE embedding_model = nomic-embed-text:v1.5
DEFINE configured_dimensions = 768
DEFINE answer_model = gemma3:4b
