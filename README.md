# Build a Local RAG Implementation with Oracle AI Vector Search and Oracle JSON

This repository walks you through how to build a local retrieval-augmented generation (RAG) implementation using Oracle AI Database, Oracle documentation PDFs, and Ollama for embedding and RAG. It doesn't require external AI service API keys or credits.

Here are the steps that can be followed to build the example:

* Download Oracle documentation PDFs, prepare JSON chunks using a Python custom utility (pdf_util.py) 

* Create a database user, configuration and staging tables to hold the chunks. 

* Generate embeddings using the **Nomic embedding model** served by Ollama, and store them  in a **JSON Collection Table**.

* Create an **HNSW vector index** directly on the JSON embedding field.

* Retrieve relevant responses through **AI Vector Search**  and use **Gemma** to generate answers with references to the source PDFs.

## Requirements

* Oracle AI Database **26ai RU 23.26.2 or later**. For experimentation, you can used free database offerings:

  * [Oracle AI Database Free]()
  * [Autonomous AI Database Free Tier]()

* **Ollama** with enough RAM/disk for `nomic-embed-text:v1.5` and `gemma3:4b`.

* **Python 3.10+** to run [pdf_util.py]() and internet access from the preparation machine to `docs.oracle.com`.

## Install and Start Ollama

On the Ollama host:

```bash
curl -fsSL https://ollama.com/install.sh
```

Verify the install:

```bash
curl -fsS http://<ollama_host>>:11434/api/tags
```
  
**Note**: Permit port 11434 only from the database host on your private network. Ollama's local API has no built-in authentication; do not expose it publicly.  

## PDFs preparation with Python utility

Install Python

```bash
sudo dnf install -y python3.11 python3.11-pip curl
```

Run the following from the directory containing `pdf_util.py`:

```bash
python3.11 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
```

PDF download and preparation run independently of Oracle. Downloading requires internet access; preparation uses the downloaded PDFs locally.


Edit `preparation.json`, the local preparation profile. The defaults use 800-character chunks and a 120-character overlap. The model name, dimensions and prefixes describe the **intended** embedding profile;  

```JSON
{
  "provider": "ollama",
  "model": "nomic-embed-text:v1.5",
  "dimensions": 768,
  "document_prefix": "search_document: ",
  "query_prefix": "search_query: ",
  "chunk_size": 800,
  "chunk_overlap": 120,
  "splitter": "recursive-character-v1",
  "distance": "COSINE"
}

```

Edit `sources.json` and save it to your working directory

```JSON
[
  {
    "id": "vector-search-26ai-feb2026",
    "title": "Oracle AI Vector Search User's Guide (26ai, February 2026)",
    "url": "https://docs.oracle.com/cd/G47991_01/vecse/ai-vector-search-users-guide.pdf"
  },
  {
    "id": "json-26ai",
    "title": "Oracle JSON Developer's Guide (26ai)",
    "url": "https://docs.oracle.com/en/database/oracle/oracle-database/26/adjsn/json-developers-guide.pdf"
  },
  {
    "id": "json-relational-duality-26ai-jan2026",
    "title": "Oracle JSON-Relational Duality Developer's Guide (26ai, January 2026)",
    "url": "https://docs.oracle.com/cd/G47991_01/jsnvu/json-relational-duality-developers-guide.pdf"
  },
  {
    "id": "oracle-text-26ai-jan2026",
    "title": "Oracle Text Application Developer's Guide (26ai, January 2026)",
    "url": "https://docs.oracle.com/cd/G47991_01/ccapp/text-application-developers-guide.pdf"
  }
]
```

Run the Python utility to download the sample documents and create the chunks file:

```bash
python pdf_util.py download
python pdf_util.py prepare
```

The output is stored in `data/chunks.ndjson`. For a small trial, use:

```bash
python pdf_util.py prepare --max-pages 40
```

The limit applies to each PDF. To use a different local profile:

```bash
python pdf_util.py prepare --config preparation.json
```

Once preparation is complete, create/configure the Oracle schema and tables using the below SQL scripts, copy `data/chunks.ndjson` to a folder accessible by the database serer , and continue with staging, embeddings and indexing.  

```bash
scp data/chunks.ndjson \
  oracle@oracle-server:/home/oracle/pdf_files/chunks.ndjson
```

## Scripts

| File | Purpose |  |
| --- | --- | --- |
| [01-create-db-user.sql](01-create-db-user.sql) | Create a new user, grant access, define the import directory, allow outbound Ollama connections | |  
| [02-json-col-configuration.sql](02-json-col-configuration.sql) | Create JSON collection, staging and configuration tables  | |
| [02a-load-chunks.sql](02a-load-chunks.sql) | Read and Load chunks into staging tables| |
| [02b-generate-embeddings.sql](02b-generate-embeddings.sql) | HTTP Call to Ollama from the Oracle server and insert JSON documents containing embeddings |  |
| [03a-index-memory.sql](03a-index-memory.sql) | Estimate HNSW memory with actual document count and Oracle's advisor | |
| [03-create-HNSW.sql](03-create-HNSW.sql) | Create the JSON expression index, inspect its status, show a query plan | |
| [04-semantic-search.sql](04-semantic-search.sql) | Embed one question and print the nearest results | |
| [05-rag-search.sql](05-rag-search.sql) | Run semantic search, generate an answer, print numbered sources  | |
| [rag-answer.txt](05-rag-search.sql) | Run semantic search, generate an answer, print numbered sources  | |
| [pdf_util.py](pdf_util.py) | `download`, `prepare`, and optional `catalog` commands | |
| [sources.json](sources.json) | Four selected Oracle documentation PDFs | |
| [sources-all.json](sources_all.json) | Subset of Oracle documentation PDFs | |
| [preparation.json](preparation.json) | Local chunking settings and intended embedding metadata| |
| [requirements.txt](requirements.txt) | Python preparation dependencies; no Oracle driver required | |
| [chunks.njson](requirements.txt) | Chunks file ready to use if you want to skip the Python preparation phase| |


## Further reading and links

### Related examples

- [JSON Full-Text Search with Oracle AI Database — example repository](https://github.com/JesusGitHubOracle/jlr-oracle-search)
- [Oracle JSON: From relational to document store](https://github.com/JesusGitHubOracle/jlr-oracle-json)

### Background and related blogs 

- [Search and Chat with Your JSON Documents Using Oracle AI Database](https://medium.com/@jesus.leonardo.robles/search-and-chat-with-your-json-documents-using-oracle-ai-database-32629956fcac)
- [Database & Cloud Technology Blog — JSON articles](https://blogs.oracle.com/coretec/category/crt-json)
- [Oracle JSON Insights](https://www.oracle.com/database/what-is-json/technologies/database/)

### Online documentation

- [Oracle AI Vector Search documentation](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/)
- [Oracle JSON in the database](https://docs.oracle.com/en/database/oracle/oracle-database/26/adjsn/json-in-oracle-database.html)
- [Query JSON data](https://docs.oracle.com/en/database/oracle/oracle-database/26/adjsn/query-json-data.html)
- [Index JSON data](https://docs.oracle.com/en/database/oracle/oracle-database/26/adjsn/overview-indexing-json-data.html)
- [SQL/JSON path expression syntax](https://docs.oracle.com/en/database/oracle/oracle-database/26/adjsn/sql-json-path-expression-syntax.html)
- [Oracle AI Database JSON Developer’s Guide](https://docs.oracle.com/en/database/oracle/oracle-database/26/adjsn/)
- [Oracle AI Vector Search User’s Guide](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/)
- [Release Update 23.26.2 — introduction of function-based HNSW indexes](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/april-2026-release-update-23.26.2.html)
- [HNSW index syntax and parameters, including function-based indexes](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/hierarchical-navigable-small-world-index-syntax-and-parameters.html) 
- [Generate answers with DBMS_VECTOR.UTL_TO_GENERATE_TEXT](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/utl_to_generate_text-dbms_vector.html)
 * [Oracle 26ai RU 23.26.2: function-based vector indexes](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/april-2026-release-update-23.26.2.html)
 * [Embedding text locally with Ollama](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/convert-text-string-embedding-locally-ollama.html)
 * [Generating text locally with Ollama](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/generate-text-locally-ollama.html)
 * [Sizing the vector pool](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/size-vector-pool.html)
