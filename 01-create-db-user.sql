-- CLEANUP,  don't run unless needed
DROP USER IF EXISTS JSON_VECTOR_PDF CASCADE;

-- Run as SYS/authorized DBA. 
-- Creates a NEW database user

CREATE USER JSON_VECTOR_PDF IDENTIFIED BY "DB23ee###12345";
ALTER USER JSON_VECTOR_PDF QUOTA UNLIMITED ON USERS;

-- Connect and create the demo tables in its own schema.
GRANT CREATE SESSION, CREATE TABLE TO JSON_VECTOR_PDF;

-- Store the documents and indexes.
-- Use DATA instead if you are using Autonomus Database.
ALTER USER JSON_VECTOR_PDF QUOTA UNLIMITED ON USERS;

-- Generate embeddings/RAG answers and read the prepared chunks file.
GRANT EXECUTE ON SYS.DBMS_VECTOR TO JSON_VECTOR_PDF;
GRANT EXECUTE ON SYS.UTL_FILE TO JSON_VECTOR_PDF;

-- create a directory to load the ckunks, chunks.ndjson
CREATE DIRECTORY PDF_CHUNKS_IMP AS '/home/oracle/pdf_files/'
GRANT READ ON DIRECTORY PDF_CHUNKS_IMP TO JSON_VECTOR_PDF;

-- The scripts call UTL_HTTP to configure HTTP connection reuse.
GRANT EXECUTE ON SYS.UTL_HTTP TO JSON_VECTOR_PDF;

-- This is required for the user to connect to Ollama for embeddings and RAG.
-- Grant network access to Ollama host and port for the new user. It allows JSON_VECTOR_PDF to make
-- outbound network connections to Ollama on port 11434
-- Replace host.containers.internal with the actual host if different, and 11434 with the actual port if different. 
BEGIN
  DBMS_NETWORK_ACL_ADMIN.APPEND_HOST_ACE(
    host => 'host.containers.internal', lower_port => 11434, upper_port => 11434,
    ace => XS$ACE_TYPE(
      privilege_list => XS$NAME_LIST('connect'),
      principal_name => UPPER('JSON_VECTOR_PDF'), principal_type => XS_ACL.PTYPE_DB
    )
  );
END;
/
-- SODA AND document API operations.
GRANT SODA_APP TO JSON_VECTOR_PDF;

 
--   Enable ORDS for MongoDB API. 
  ORDS_ADMIN.ENABLE_SCHEMA(
    p_enabled             => TRUE,
    p_schema              => 'JSON_VECTOR_PDF',
    p_url_mapping_pattern => 'JSON_VECTOR_PDF',
    p_auto_rest_auth      => FALSE  
  );
  COMMIT;
END;
/