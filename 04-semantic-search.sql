-- 
SET DEFINE OFF
SET SQLFORMAT default
SET TERMOUT ON
SET HEADING ON
SET FEEDBACK ON
SET LONG 1000000
SET LONGCHUNKSIZE 1000000
SET LINESIZE 120
SET PAGESIZE 500
SET WRAP ON
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK

VARIABLE query_vector_json CLOB
VARIABLE top_k NUMBER
VARIABLE max_distance NUMBER
VARIABLE sources_json CLOB
VARIABLE question VARCHAR2(8000)
-- generate the query vector from the question using the embedding model and settings.
BEGIN
    :question :=
        'What are the differences between document centric and data centric approaches?';
END;
/

BEGIN
    :sources_json := NULL;

    UTL_HTTP.SET_DETAILED_EXCP_SUPPORT(TRUE);
    UTL_HTTP.SET_PERSISTENT_CONN_SUPPORT(TRUE, 4);

    SELECT VECTOR_SERIALIZE(
               DBMS_VECTOR.UTL_TO_EMBEDDING(
                   TO_CLOB(
                       JSON_VALUE(c.SETTINGS, '$.query_prefix')
                   ) || :question,
                   JSON_OBJECT(
                       'provider' VALUE 'ollama',
                       'host' VALUE 'local',
                       'url' VALUE
                           RTRIM(
                               JSON_VALUE(
                                   r.SETTINGS, '$.ollama_base_url'
                               ),
                               '/'
                           ) || '/api/embeddings',
                       'model' VALUE
                           JSON_VALUE(c.SETTINGS, '$.model'),
                       'transfer_timeout' VALUE
                           JSON_VALUE(
                               r.SETTINGS, '$.timeout_seconds'
                               RETURNING NUMBER
                           )
                       RETURNING JSON
                   )
               )
               RETURNING CLOB
           ),
           JSON_VALUE(
               r.SETTINGS, '$.top_k' RETURNING NUMBER
           ),
           JSON_VALUE(
               r.SETTINGS, '$.max_distance' RETURNING NUMBER
           )
    INTO :query_vector_json, :top_k, :max_distance
    FROM PDF_RAG_CONFIG c
    CROSS JOIN PDF_RAG_RUNTIME r
    WHERE c.ID = 1
      AND r.ID = 1;

    UTL_HTTP.SET_PERSISTENT_CONN_SUPPORT(FALSE, 0);
END;
/

-- Retrieve the nearest chunks and collect them into a numbered array.
BEGIN
    WITH nearest AS (
        SELECT DATA,
               VECTOR_DISTANCE(
                   JSON_VALUE(
                       DATA, '$.embedding'
                       RETURNING VECTOR(768, FLOAT32)
                   ),
                   TO_VECTOR(
                       :query_vector_json, 768, FLOAT32
                   ),
                   COSINE
               ) AS distance
        FROM PDF_DOC_CHUNKS
        ORDER BY distance
        FETCH APPROX FIRST :top_k ROWS ONLY
        WITH TARGET ACCURACY 95
    ),
    numbered AS (
        SELECT DATA,
               distance,
               ROW_NUMBER() OVER (
                   ORDER BY distance,
                            JSON_VALUE(DATA, '$.chunk_id')
               ) AS source_no
        FROM nearest
        WHERE distance <= :max_distance
    )
    SELECT JSON_ARRAYAGG(
               JSON_OBJECT(
                   'source' VALUE source_no,
                   'title' VALUE JSON_VALUE(DATA, '$.title'),
                   'page' VALUE
                       JSON_VALUE(
                           DATA, '$.page' RETURNING NUMBER
                       ),
                   'url' VALUE
                       JSON_VALUE(DATA, '$.source_url')
                       || '#page='
                       || TO_CHAR(
                           JSON_VALUE(
                               DATA, '$.page' RETURNING NUMBER
                           ),
                           'FM9999990'
                       ),
                   'distance' VALUE distance,
                   'text' VALUE
                       JSON_VALUE(
                           DATA, '$.text' RETURNING CLOB
                       )
                   RETURNING CLOB
               )
               ORDER BY source_no
               RETURNING CLOB
           )
    INTO :sources_json
    FROM numbered;
END;
/

-- Display the results
COLUMN source_no FORMAT 99 HEADING 'Source'
COLUMN title FORMAT A75 WORD_WRAPPED HEADING 'Document'
COLUMN pdf_page FORMAT 9999 HEADING 'Page'
COLUMN distance FORMAT 0.0000 HEADING 'Distance'
COLUMN text FORMAT A115 WORD_WRAPPED HEADING 'Excerpt'

SELECT source_no,
       title,
       pdf_page,
       distance,
       text
FROM JSON_TABLE(
    :sources_json,
    '$[*]'
    COLUMNS (
        source_no NUMBER         PATH '$.source',
        title     VARCHAR2(4000) PATH '$.title',
        pdf_page  NUMBER         PATH '$.page',
        distance  NUMBER         PATH '$.distance',
        text      CLOB           PATH '$.text'
    )
)
ORDER BY source_no;

/*
Document              Page Excerpt                                                                                              Distance
-------------------- ----- ---------------------------------------------------------------------------------------------------- --------
Oracle                  18 The unspoken problem presented by document-centric applications is that a JSON document                0.2740
JSON-Relational            is only hierarchical. And no single hierarchy fits the bill for everything, even for the same                
Duality Developer's        application.                                                                                                 
Guide (26ai, January       Consider a scheduling application involving students, teachers, and courses. A student                       
2026)                      document contains information about the courses the student is enrolled in. A teacher                        
                           document contains information about the courses the teacher teaches. A course document                       
                           contains information about the students enrolled in the course. The problem is that the same                 
                           information is present in multiple kinds of documents, in the same or different forms. And it's              
                           left to applications that use these documents to manage this inherent sharing.                               

Oracle                  17 Operations                                                                                             0.2944
JSON-Relational            Keyword UPDATE means that the annotated data can be updated. Keywords INSERT and                             
Duality Developer's        DELETE mean that the fields/columns covered by the annotation can be inserted or deleted,                    
Guide (26ai, January       respectively.                                                                                                
2026)                      Document-Centric Use Case for JSON-Relational Duality                                                        
                           Developers of document-centric applications can use duality views to interface with, and                     
                           leverage, normalized relational data stored in tables.                                                       
                           Document-centric use case:                                                                                   
                           • You have, or you will develop, one or more applications that are document-centric; that is,                
                           they use JSON documents as their primary data. For the most part, you want your                              
                           applications to be able to manipulate (query, update) documents in the ways you're used                      
                           to, using your usual drivers, frameworks, tools, development methods, and programming                        
                           languages.                                                                                                   

Oracle                  12 • Document-centric applications can use document APIs, such as Oracle Database API for                 0.2980
JSON-Relational            MongoDB and Oracle REST Data Services (ORDS), or they can use database SQL/                                  
Duality Developer's        JSON1 functions. Developers can manipulate duality-view documents realized by duality                        
Guide (26ai, January       views in the ways they're used to, with their usual drivers, frameworks, tools, and                          
2026)                      development methods. In particular, they can use any programming languages - JSON                            
                           documents are the lingua franca.                                                                             
                           • Other applications, such as database analytics, reporting, and machine learning, can make                  
                           use of the same data relationally (directly as table rows and columns), using languages                      
                           such as SQL, PL/SQL, C, and JavaScript. Developers need not adapt an existing database                       
                           feature or code that makes use of table data to instead use JSON documents.                                  

Oracle                  14 applications. You sometimes want the views and their documents to be updatable, partially or           0.2996
JSON-Relational            wholly.                                                                                                      
Duality Developer's        The other main use case for duality views is described in Document-Centric Use Case for                      
Guide (26ai, January       JSON-Relational Duality: document-centric application development, where developers start                    
2026)                      with JSON documents that they want to work with (typically based on application objects), or at              
                           least with a model of those documents. In that context, creating duality views involves these                
                           steps:                                                                                                       
                           1. Analyzing the existing (or expected) document sets to define normalized entities and                      
                           relations that represent the underlying logic of the different kinds of documents. (See Car-                 
                           Racing Example, Entity Relationships.)                                                                       
                           Chapter 1                                                                                                    
                           Table-Centric Use Case for JSON-Relational Duality                                                           
                           JSON-Relational Duality Developer's Guide                                                                    

Oracle                  14 JSON schemas to constrain or validate JSON data                                                        0.3134
JSON-Relational            • json-schema.org for information about JSON Schema                                                          
Duality Developer's        Table-Centric Use Case for JSON-Relational Duality                                                           
Guide (26ai, January       Developers of table-centric database applications can use duality views to interface with, and               
2026)                      leverage, applications that make use of JSON documents. Duality views map relational table                   
                           data to documents.                                                                                           
                           Table-centric use case: You have, or you will develop, one or more applications that are                     
                           table-centric; that is, they primarily use normalized relational data. At the same time, you have            
                           a need to present JSON-document views of some of your table data to (often client)                           
                           applications. You sometimes want the views and their documents to be updatable, partially or

*/
