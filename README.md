# Ask Oracle Docs: Semantic Search and RAG in Oracle AI Database using Oracle JSON  

This repository walks you through extending semantic search JSON documents with retrieval-augmented generation (RAG) in Oracle AI Database. It usess Oracle documentation PDFs, and local Ollama models. Python downloads PDFs and prepares JSON chunks. SQL and anonymous PL/SQL load those chunks, generate embeddings, index the JSON embedding field, retrieve relevant passages, and ask a local language model to answer with source references.

This directory is self-contained. It uses **Nomic embeddings and Gemma**, matching the blog's executable examples.  

## Requirements

- Oracle AI Database **26ai RU 23.26.2 or later**, with vector memory available in the target PDB and instance. Function-based HNSW indexes on JSON fields require this release or later.
- A DBA connection for user creation, directory/network grants, and memory configuration; an application connection for the remaining scripts.
- SQLcl recommended. Oracle SQL Developer for VS Code: use **Run in SQLcl** on each entire SQL file. SQL*Plus also runs the SQL; it may report `SET SQLFORMAT` as an unknown client option, which does not affect database execution.
- Python 3.10+, pip/venv, and internet access from the preparation machine to `docs.oracle.com`.
- Ollama with enough RAM/disk for `nomic-embed-text:v1.5` and `gemma3:4b`.
- A server directory readable by the Oracle operating-system account for `chunks.ndjson`.

The examples use `JSON_VECTOR_PDF` in `FREEPDB1`. Change these for Base Database Service or another PDB. The preparation machine, Oracle server, and Ollama host can be different machines.

## Files

| File | Purpose | Run as / where |
| --- | --- | --- |
| [00-settings.sql](00-settings.sql) | Editable schema, PDB, import path, models, dimensions, and Ollama hostname | Edit before setup |
| [01-create-db-user.sql](01-create-db-user.sql) | Create a new user, grant access, define the import directory, allow outbound Ollama connections | SYS/DBA SQL session |
| [02-install-ollama.sh](02-install-ollama.sh) | Install/start Ollama on Linux and pull the two models; support an existing Mac installation | Ollama host shell |
| [03-configure-environment.txt](03-configure-environment.txt) | Python environment and connection instructions | Preparation machine shell |
| [02-json-col-configuration.sql](02-json-col-configuration.sql) | Create collection/staging/configuration tables and initial settings | Application SQL session |
| [02a-load-chunks.sql](02a-load-chunks.sql) | Read NDJSON into staging using `UTL_FILE` | Application SQL session |
| [02b-generate-embeddings.sql](02b-generate-embeddings.sql) | Call Ollama from Oracle and insert JSON documents containing embeddings | Application SQL session |
| [03a-index-memory.sql](03a-index-memory.sql) | Estimate HNSW memory with actual document count and Oracle's advisor | Application SQL session |
| [03-create-HNSW.sql](03-create-HNSW.sql) | Create the JSON expression index, inspect its status, show a query plan | Application SQL session |
| [04-semantic-search.sql](04-semantic-search.sql) | Embed one question and print the nearest excerpts | Application SQL session |
| [05-rag-search.sql](05-rag-search.sql) | Retrieve evidence, generate an answer, print numbered sources, spool results | Application SQL session |
| [pdf_util.py](pdf_util.py) | `download`, `prepare`, and optional `catalog` commands | Python shell environment |
| [sources.json](sources.json) | Four selected Oracle documentation PDFs | Edit before downloading |
| [requirements.txt](requirements.txt) | Python dependencies for preparation only | pip |
| [.env.example](.env.example) | Application database connection template | Copy to private `.env` |

The separate shell and text filenames follow the requested names; **follow the order below**, rather than sorting all files by their numeric prefix.

## 1. Start Ollama

On the Ollama host:

```bash
bash 02-install-ollama.sh
curl -fsS http://127.0.0.1:11434/api/tags
```

On a Mac, install [Ollama](https://ollama.com/download/mac) first. The script opens the installed application if needed. You can also start it with `open -a Ollama`. The app's integrations screen needs no selection for this demo. If running the CLI server directly, use `ollama serve` in a separate terminal.

Edit `00-settings.sql`. Its `ollama_host` must be reachable **from the database server**, not just from your laptop:

| Deployment | Typical `ollama_host` |
| --- | --- |
| Oracle and Ollama on the same Linux host | `127.0.0.1` |
| Oracle in the Mac's Podman container, Ollama on that Mac | `host.containers.internal` |
| Oracle BaseDB and Ollama on another machine | Private hostname or IP of that machine |

If Oracle is on another machine/container, Ollama must listen on a reachable interface. For a Linux systemd installation:

```bash
sudo systemctl edit ollama
```

Add:

```ini
[Service]
Environment="OLLAMA_HOST=0.0.0.0:11434"
```

Then:

```bash
sudo systemctl daemon-reload
sudo systemctl restart ollama
```

For the Mac app, quit Ollama, then run:

```bash
launchctl setenv OLLAMA_HOST "0.0.0.0:11434"
open -a Ollama
```

Permit port 11434 only from the database host on your private network. Ollama's local API has no built-in authentication; do not expose it publicly. From the **Oracle server/container**, test the same hostname configured in `00-settings.sql`:

```bash
curl -fsS http://host.containers.internal:11434/api/tags
```

Replace that hostname for Linux/BaseDB. This shell test checks network reachability; Oracle's network ACL is configured separately by `01-create-db-user.sql`.

## 2. Create and configure the database schema

Create the import folder **on the database server**, for example:

```bash
sudo install -d -o oracle -g oinstall -m 750 /home/oracle/pdf_files
```

For the existing Podman demo:

```bash
podman exec --user root oracle-free mkdir -p /home/oracle/pdf_files
podman exec --user root oracle-free chown oracle:oinstall /home/oracle/pdf_files
```

Review all values in `00-settings.sql`; use simple Oracle identifiers and paths without SQL quote characters. As SYS/DBA connected to the CDB root:

```sql
@01-create-db-user.sql
```

The script prompts for a password and creates a **new** user. Choose a password without double quotes or `&` for this SQL*Plus substitution example. The script refuses to replace an existing user or redirect an existing directory object to another path. The `USERS` tablespace quota is 1 GiB; adjust for your environment.

If reusing `JSON_VECTOR_PDF`, skip user creation. A DBA should review/apply the grants, directory definition, and ACL block from `01-create-db-user.sql` for that existing user in the correct PDB. Use a different directory object name if `PDF_IMPORT` is already used for another location. There is no need to drop the user or its documents.

Connect as the application user to its **PDB service**, then run:

```sql
@02-json-col-configuration.sql
```

This creates:

| Table | Contents |
| --- | --- |
| `PDF_CHUNKS_STAGE` | Prepared chunks without embeddings; replaceable input staging |
| `PDF_DOC_CHUNKS` | JSON collection containing chunk text, metadata, and embedding arrays |
| `PDF_RAG_CONFIG` | One `ID=1` JSON profile: Nomic, 768 dimensions, document/query prefixes, 800-character chunks, 120-character overlap, cosine distance |
| `PDF_RAG_RUNTIME` | One `ID=1` JSON object: database-side Ollama URL, Gemma answer model, top 5, maximum distance 0.65, timeout 300 seconds |

Existing settings are preserved on rerun. Editing `00-settings.sql` initializes fresh rows; it does **not** overwrite existing configuration. To change a runtime value explicitly:

```sql
UPDATE PDF_RAG_RUNTIME
SET SETTINGS = JSON_TRANSFORM(SETTINGS,
  SET '$.ollama_base_url' = 'http://127.0.0.1:11434')
WHERE ID=1;
COMMIT;
```

Use the URL appropriate for the **database**. Grant an ACL for a new hostname if it changes. Keep model, dimensions and prefixes consistent for documents and questions. For a different embedding model, use a fresh schema or deliberately rebuild the corpus and index; chunk-ID resume is not a model migration mechanism.

## 3. Prepare PDFs with Python

In a normal shell, from this directory:

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
cp .env.example .env
chmod 600 .env
```

Edit `.env` with the application's `ORACLE_USER` and `ORACLE_DSN`. Leave `ORACLE_PASSWORD` unset to receive a password prompt, or store it privately in `.env`. Never commit `.env`. Python uses the thin Oracle driver; no Oracle client installation is required for this connection.

Model settings do not belong in `.env`: `prepare` reads `PDF_RAG_CONFIG`, which must already exist. The selected PDFs in `sources.json` are the AI Vector Search User's Guide, JSON Developer's Guide, JSON-Relational Duality Developer's Guide, and Oracle Text Application Developer's Guide.

```bash
python pdf_util.py download
python pdf_util.py prepare
```

For a small trial, use `python pdf_util.py prepare --max-pages 2`; this limits **each PDF**. A later full `prepare` replaces the local chunks file. Download skips existing PDFs; add `--refresh` to retrieve them again. Optional `catalog` discovers directly linked PDFs into a separate manifest; review that manifest before using it.

Output is `data/chunks.ndjson`: one JSON document per text chunk, with title, URL, physical PDF page, printed page label, text, stable chunk ID, source hash, and embedding profile. The chunker uses character counts, not token counts, and skips pages without extractable text. Scanned PDFs need OCR beforehand. Python makes no embedding or generation API calls.

Dependencies: `oracledb` reads the database profile, `pypdf` extracts PDF text, `langchain-text-splitters` splits it, `python-dotenv` reads `.env`, and `certifi` supplies download trust roots. The splitter brings in LangChain Core transitively. Ollama's Python SDK and LangChain Ollama adapter are unnecessary because Oracle calls Ollama directly.

## 4. Copy and load the chunks

The SQL `DIRECTORY` points to a server folder, never automatically to your Mac's filesystem. Copy the generated file there. For Podman:

```bash
podman cp data/chunks.ndjson oracle-free:/home/oracle/pdf_files/chunks.ndjson
podman exec --user root oracle-free chown oracle:oinstall /home/oracle/pdf_files/chunks.ndjson
podman exec --user root oracle-free chmod 640 /home/oracle/pdf_files/chunks.ndjson
```

For a remote Linux server, use `scp`, then have its owner put the file in the configured folder with Oracle read permission. The SQL directory grant alone does not grant operating-system file access.

As the application user:

```sql
@02a-load-chunks.sql
@02b-generate-embeddings.sql
```

The first script replaces **staging only**. The second calls `DBMS_VECTOR.UTL_TO_EMBEDDING` with each chunk's document prefix and text, serializes the vector to a JSON array, and inserts it into `PDF_DOC_CHUNKS.DATA.embedding`. Existing target chunk IDs are skipped, and successful inserts are committed.

A failed insert statement does not preserve its partial progress. For incremental commits, add `AND ROWNUM <= 32` to the final `WHERE` in `02b` and rerun the whole script until zero rows are inserted. Keep the same model/profile while resuming. Loading a different source snapshot does not delete old target chunks automatically.

Run the whole embedding file in one session: it enables HTTP connection reuse before bulk calls. It reads configuration directly from tables, avoiding the client CLOB-bind issue seen with `INSERT ... SELECT` in some SQL Developer/SQLcl versions.

## 5. Size memory before creating HNSW

Run the estimate first, as the application user:

```sql
@03a-index-memory.sql
```

A rough FLOAT32 estimate in bytes is `1.3 × number_of_vectors × dimensions × 4`. It is a starting point, not a sizing guarantee. The script also calls `DBMS_VECTOR.INDEX_VECTOR_MEMORY_ADVISOR` with the actual vector count, dimensions, and target accuracy; prefer its estimate and allow headroom for construction, existing indexes, and growth.

For example, 5,556 vectors × 768 dimensions gives about 21.2 MiB by the rough formula. The observed advisor estimate was 29,127,111 bytes, approximately 27.8 MiB. A nominal 128 MiB pool may still fail if other indexes already consume most of it. Schemas in a PDB share its allocation. Root/container rows from `V$VECTOR_MEMORY_POOL` are not independent amounts to add together.

As SYS/DBA, inspect memory before changing it:

```sql
SHOW CON_NAME
SHOW PARAMETER vector_memory_size
SELECT pool,
       ROUND(alloc_bytes/POWER(1024,2),2) AS allocated_mib,
       ROUND(used_bytes/POWER(1024,2),2) AS used_mib,
       con_id
FROM v$vector_memory_pool;
```

Example for a small demo on a database configured to permit dynamic vector-pool resizing:

```sql
ALTER SESSION SET CONTAINER=CDB$ROOT;
ALTER SYSTEM SET vector_memory_size=256M SCOPE=BOTH;
ALTER SESSION SET CONTAINER=FREEPDB1;
ALTER SYSTEM SET vector_memory_size=256M SCOPE=BOTH;
```

Change the PDB name and size for your deployment. Check total SGA capacity, other PDBs, and the advisor result. If your configuration rejects a dynamic change, a DBA must set the supported SPFILE value and schedule the appropriate database/PDB restart. These scripts do not restart the database. A PDB setting alone cannot create capacity unavailable at the instance level.

Once adequate free vector memory is available, reconnect as the application user:

```sql
@03-create-HNSW.sql
```

This creates an online, cosine HNSW index directly on:

```sql
JSON_VALUE(DATA,'$.embedding' RETURNING VECTOR(768,FLOAT32))
```

There is no separate vector column or embeddings table. Run the CREATE once; it deliberately does not drop an existing index. The script also prints the advisor output, index status, configuration, and an example execution plan. For very small corpora the optimizer may prefer another access path.

Additional status checks, from a second application connection if creation is running:

```sql
SET SERVEROUTPUT ON
BEGIN
  DBMS_VECTOR.GET_INDEX_STATUS(USER,'PDF_CHUNKS_HNSW_IDX');
END;
/
SELECT index_name,index_type,index_subtype,status
FROM user_indexes
WHERE index_name='PDF_CHUNKS_HNSW_IDX';
```

An index may not appear in another session until its creation reaches a visible state. Confirm the connected owner/PDB if status says “Not Found.” Database metadata status is not a percentage-complete meter. The `EXPLAIN PLAN` in `03-create-HNSW.sql` shows the planned access path; it does not measure actual recall or runtime.

## 6. Run semantic search and RAG

Each file is independent. Edit only the `:question` assignment near the top, then run the **entire** file as the application user:

```sql
@04-semantic-search.sql
@05-rag-search.sql
```

Semantic search generates a query embedding with the configured query prefix, retrieves up to `top_k` approximate nearest neighbors, and filters by `max_distance`. Lower cosine distance means greater similarity. `WITH TARGET ACCURACY 95` is a retrieval accuracy target, not a 95% relevance guarantee or answer confidence score.

RAG does its own retrieval, numbers the excerpts, sends them and the question to Gemma, and prints the answer followed by a separate source table with PDF-page links. With no matching excerpts it prints “No supporting excerpts found.” Source references help review the answer but do not prove that each generated claim is supported.

The RAG script explicitly restores terminal output and CLOB formatting and writes `rag-answer.txt` in SQLcl's **current working directory** (replaced on each run). It displays “Generating an answer” before the local model call, which may take minutes on a CPU. `HOST pwd` in SQLcl shows that directory. Run from a writable directory. This avoids the huge, side-by-side answer/evidence JSON output from the draft.

## Troubleshooting

- **`ORA-29273` / provider error:** check the URL in `PDF_RAG_RUNTIME`, model availability (`ollama list`), Ollama listener, firewall, and the application user's exact hostname/port ACL. `localhost` means the Oracle server/container when used inside the database.
- **`ORA-51962`:** inspect used vector memory in the correct PDB and existing indexes, then revisit the advisor and both instance/PDB settings. The full configured pool is not necessarily free for this index.
- **Blank output or disappearing text:** run the complete SQL file with SQLcl; avoid selecting only the final query or mixing separate terminal sessions. Search files set `TERMOUT ON`, headings, feedback, wrapping, and CLOB display sizes. Check `rag-answer.txt` after RAG completes.
- **`source .../.venv/bin/activate` at `SQL>`:** that is a shell command. Activate `.venv` in a normal terminal, not in SQLcl. If VS Code injects activation into SQLcl, disable Python terminal activation for that workspace; activate manually only in the normal shell.
- **No rows from config queries:** verify schema, PDB, and the `ID=1` row. `JSON_VALUE` returns SQL NULL for a missing key by default; inspect `JSON_SERIALIZE(SETTINGS RETURNING CLOB PRETTY)`.
- **No search evidence:** inspect the excerpts using `04`, the chosen PDFs, question, and configured maximum distance. Model settings/prefixes must match the stored embeddings.

## References

- [Oracle 26ai RU 23.26.2: function-based vector indexes](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/april-2026-release-update-23.26.2.html)
- [Embedding text locally with Ollama](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/convert-text-string-embedding-locally-ollama.html)
- [Generating text locally with Ollama](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/generate-text-locally-ollama.html)
- [Sizing the vector pool](https://docs.oracle.com/en/database/oracle/oracle-database/26/vecse/size-vector-pool.html)
- [Installing Ollama on Linux](https://docs.ollama.com/linux)

## Validation

The bundle was exercised on Oracle AI Database 26ai Free 23.26.3.0.0 in a separate test schema: Python prepared eight real PDF chunks, Oracle generated 768-dimensional Nomic embeddings, the JSON HNSW index was created, and its plan showed `VECTOR INDEX HNSW SCAN`. Semantic retrieval and Gemma RAG ran through the bundled SQLcl 26.3 client. This is a functional smoke test, not a retrieval-quality benchmark or a full four-book ingestion test. The installer was checked for shell syntax and help output; it was not used to reinstall Ollama.

The blog PDF clips some long code lines. These files reconstruct those statements from the repository's matching SQL and keep the import directory, filenames, table configuration, and local models consistent.
