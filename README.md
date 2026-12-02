# Build a Local RAG Implementation with Oracle AI Vector Search and Oracle JSON

This repository demonstrates local retrieval-augmented generation (RAG) using Oracle documentation PDFs, Oracle AI Database, and Ollama. Nomic generates embeddings, and Gemma answers questions using retrieved excerpts and source references. No external AI service API keys or credits are required.

The demo covers these steps:

- Download PDFs and prepare JSON chunks with `pdf_util.py`.
- Load chunks into Oracle and store embeddings alongside their text and metadata.
- Create an HNSW vector index directly on the JSON embedding field.
- Retrieve relevant passages with semantic search and generate RAG answers with Gemma.

## Requirements

- **Oracle AI Database 26ai RU 23.26.2 or later**, with sufficient vector memory at the instance and PDB levels. [Oracle AI Database Free](https://www.oracle.com/database/free/get-started/) can be used for this demo.
- **Ollama**, with sufficient RAM and disk space for `nomic-embed-text:v1.5` and `gemma3:4b`.
- **Python 3.10+ and pip**, with internet access for downloading PDFs and dependencies.
- **SQLcl**, a DBA connection for setup, and an application-user connection for loading and search.

The SQL setup below targets Oracle Database Free or another customer-managed database. [Autonomous AI Database Free Tier](https://www.oracle.com/autonomous-database/free-trial/) requires different user, file-transfer, network, and memory setup.

## Install and start Ollama

On a **Linux Ollama host**:

```bash
curl -fsSL https://ollama.com/install.sh | sh
sudo systemctl enable --now ollama
```

For macOS or Windows, install and start the [Ollama application](https://ollama.com/download). On the Ollama host, download the models and verify the service:

```bash
ollama pull nomic-embed-text:v1.5
ollama pull gemma3:4b
ollama list
curl -fsS "http://127.0.0.1:11434/api/tags"
```

If Oracle runs on another machine or in a container, [configure Ollama to accept connections](https://docs.ollama.com/faq#how-do-i-configure-ollama-server), for example with `OLLAMA_HOST=0.0.0.0:11434`, and restart it. Permit access only from the database host on your private network; the local Ollama API has no built-in authentication.

## Prepare PDFs with Python

A virtual environment is **recommended**, but is not required by the utility itself. Some OS-managed Python installations require an isolated environment to install packages; see the [Python virtual-environment guide](https://docs.python.org/3/library/venv.html).

From the directory containing `pdf_util.py`, install the dependencies in your chosen Python environment:

```bash
python -m pip install -r requirements.txt
```

Use `python3` or `py` instead if that invokes your Python 3.10+ interpreter. PDF preparation runs independently of Oracle and Ollama.

Review [sources.json](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/sources.json) to choose the PDFs and [preparation.json](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/preparation.json) for the local profile. Defaults are 800-character chunks, 120-character overlap, and intended Nomic embedding metadata. Python records that metadata but generates no embeddings.

```bash
python pdf_util.py download
python pdf_util.py prepare
```

Output is `data/chunks.ndjson`. For a small trial, run `python pdf_util.py prepare --max-pages 40`; the limit applies to each PDF. A custom local profile can be selected with `--config path/to/profile.json`.

Alternatively, download the supplied [chunks.ndjson](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/chunks.ndjson) and copy it to the database server, skipping Python preparation.

## Configure Oracle and run the SQL

Run whole SQL files with SQLcl. The defaults use schema `JSON_VECTOR_PDF`, PDB `FREEPDB1`, and import directory object `PDF_IMPORT`.

1. Edit [00-settings.sql](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/00-settings.sql): set the PDB, schema, tablespace, import path, and Ollama hostname/port. Use `127.0.0.1` for the same Linux host, `host.containers.internal` for Oracle in Podman on the Mac, or the appropriate private address. This hostname must be reachable **from Oracle**. Keep the embedding model, dimensions, and prefixes consistent with `preparation.json`; the supplied vector expressions use 768 dimensions.
2. On the database server, as the Oracle OS account, create the folder matching `import_path` and copy in the chunks file. For a remote server:

   ```bash
   ssh oracle@oracle-server 'mkdir -p /home/oracle/pdf_files'
   scp data/chunks.ndjson oracle@oracle-server:/home/oracle/pdf_files/chunks.ndjson
   ```

   For the local Podman container instead:

   ```bash
   podman exec --user oracle oracle-free mkdir -p /home/oracle/pdf_files
   podman cp data/chunks.ndjson oracle-free:/home/oracle/pdf_files/chunks.ndjson
   podman exec --user root oracle-free chown oracle:oinstall /home/oracle/pdf_files/chunks.ndjson
   ```

3. As **SYS/authorized DBA**, run the user setup; it selects the configured PDB and prompts for a password:

   ```sql
   @01-create-db-user.sql
   ```

   It refuses to overwrite an existing user or redirect an existing directory object. To reuse a schema, apply only the required grants, directory setup and ACL block as a DBA. ORDS is optional; its example block is commented out.
4. Connect as the **application user in the target PDB**, then configure, load, embed, and estimate memory:

   ```sql
   CONNECT JSON_VECTOR_PDF@localhost:1521/FREEPDB1
   @02-json-col-configuration.sql
   @02a-load-chunks.sql
   @02b-generate-embeddings.sql
   @03a-index-memory.sql
   ```

   Adjust the connection for your deployment. Existing configuration rows are preserved; changing `00-settings.sql` does not update them automatically. Review/update `PDF_RAG_CONFIG` and `PDF_RAG_RUNTIME` explicitly when reusing a schema. Staging is replaced on reload; existing collection documents are preserved.
5. Review the advisor estimate and available vector memory **before index creation**. A DBA can inspect `V$VECTOR_MEMORY_POOL`. If more memory is needed, choose suitable values for the workload; this is a small, manually sized demo example:

   ```sql
   ALTER SESSION SET CONTAINER=CDB$ROOT;
   ALTER SYSTEM SET VECTOR_MEMORY_SIZE=256M SCOPE=BOTH;
   ALTER SESSION SET CONTAINER=FREEPDB1;
   ALTER SYSTEM SET VECTOR_MEMORY_SIZE=256M SCOPE=BOTH;
   ```

   The PDB value is a usage limit within the shared instance pool, not additional reserved memory. Check SGA capacity and existing usage. These commands do not apply to Autonomous Database; see [vector-pool sizing](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/size-vector-pool.html).
6. Reconnect as the **application user** to create the index once, then run either search example:

   ```sql
   @03-create-HNSW.sql
   @04-semantic-search.sql
   @05-rag-search.sql
   ```

   Edit the question near the top of each search script. RAG prints the answer and source links and replaces `rag-answer.txt` in SQLcl's current working directory. Generated answers and citations should be checked against the source excerpts.

## Scripts and sample files

| File | Purpose |
| --- | --- |
| [00-settings.sql](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/00-settings.sql) | Database setup values: schema, PDB, import directory and Ollama endpoint. |
| [01-create-db-user.sql](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/01-create-db-user.sql) | Create a new user and grant package, directory and network access. |
| [02-json-col-configuration.sql](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/02-json-col-configuration.sql) | Create the collection, staging and configuration tables and initial settings. |
| [02a-load-chunks.sql](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/02a-load-chunks.sql) | Read the NDJSON file into staging. |
| [02b-generate-embeddings.sql](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/02b-generate-embeddings.sql) | Call Ollama from Oracle and insert JSON documents with embeddings. |
| [03a-index-memory.sql](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/03a-index-memory.sql) | Estimate index memory using the actual vector count. |
| [03-create-HNSW.sql](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/03-create-HNSW.sql) | Create the HNSW index, inspect its status and display a query plan. |
| [04-semantic-search.sql](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/04-semantic-search.sql) | Retrieve relevant passages for a question. |
| [05-rag-search.sql](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/05-rag-search.sql) | Run retrieval and generate an answer with numbered sources. |
| [rag-answer.txt](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/rag-answer.txt) | Sample generated answer and source list. |
| [pdf_util.py](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/pdf_util.py) | Download PDFs and prepare JSON chunks without an Oracle connection. |
| [sources.json](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/sources.json) | The selected Oracle documentation PDFs. |
| [sources-all.json](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/sources-all.json) | An extended manifest of Oracle documentation PDFs. |
| [preparation.json](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/preparation.json) | Local chunking settings and intended embedding metadata. |
| [requirements.txt](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/requirements.txt) | Python preparation dependencies. |
| [chunks.ndjson](https://github.com/JesusGitHubOracle/jlr-oracle-json-vector-pdf/blob/main/chunks.ndjson) | Prepared sample chunks for skipping Python preparation. |

## Further reading and links

### Related repos and blogs

- [JSON Full-Text Search with Oracle AI Database ](https://github.com/JesusGitHubOracle/jlr-oracle-search)
- [Oracle JSON: From relational to document store](https://github.com/JesusGitHubOracle/jlr-oracle-json)
- Build a Local RAG Implementation with Oracle AI Vector Search and Oracle JSON (blog link to be added after publication)
- [Search and Chat with Your JSON Documents Using Oracle AI Database](https://medium.com/@jesus.leonardo.robles/search-and-chat-with-your-json-documents-using-oracle-ai-database-32629956fcac)
- [Database & Cloud Technology Blog — JSON articles](https://blogs.oracle.com/coretec/category/crt-json)
- [Oracle JSON Insights](https://www.oracle.com/database/what-is-json/technologies/database/)

### Online documentation

- [Oracle AI Vector Search documentation](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/)
- [Oracle JSON in the database](https://docs.oracle.com/en/database/oracle/oracle-database/26/adjsn/json-in-oracle-database.html)
- [Oracle AI Database JSON Developer’s Guide](https://docs.oracle.com/en/database/oracle/oracle-database/26/adjsn/)
- [Introduction of function-based HNSW indexes](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/april-2026-release-update-23.26.2.html)
- [Embedding text locally with Ollama](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/convert-text-string-embedding-locally-ollama.html)
- [Generating text locally with Ollama](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/generate-text-locally-ollama.html)
- [Sizing the vector pool](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/size-vector-pool.html)
