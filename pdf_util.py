"""Download PDFs and prepare JSON chunks without an Oracle connection or model calls."""
from __future__ import annotations
import argparse, hashlib, json, os, re, sys, ssl
import certifi
from dataclasses import dataclass
from html.parser import HTMLParser
from pathlib import Path
from typing import Iterator
from urllib.parse import urljoin, urlparse
from urllib.request import Request, urlopen
from dotenv import load_dotenv
from langchain_text_splitters import RecursiveCharacterTextSplitter
from pypdf import PdfReader
ROOT = Path(__file__).resolve().parent
load_dotenv(ROOT / '.env')
TLS_CONTEXT = ssl.create_default_context(cafile=os.getenv('SSL_CERT_FILE') or certifi.where())
DATA = ROOT / 'data'
CHUNKS = DATA / 'chunks.ndjson'
BOOKS = 'https://docs.oracle.com/en/database/oracle/oracle-database/26/books.html'
PREPARATION_CONFIG = ROOT / 'preparation.json'


@dataclass(frozen=True)
class Settings:
    provider: str = 'ollama'
    model: str = 'nomic-embed-text:v1.5'
    dimensions: int = 768
    document_prefix: str = 'search_document: '
    query_prefix: str = 'search_query: '
    chunk_size: int = 800
    chunk_overlap: int = 120

    def __post_init__(self):
        if self.provider != 'ollama':
            raise ValueError('This preparation demo requires the Ollama profile.')
        if not isinstance(self.dimensions, int) or isinstance(self.dimensions, bool) or (not 1 <= self.dimensions <= 4096):
            raise ValueError('Embedding dimensions must be between 1 and 4096.')
        if any(isinstance(v, bool) or not isinstance(v, int) for v in (self.chunk_size, self.chunk_overlap)):
            raise ValueError('Chunk size and overlap must be integers.')
        if not 100 <= self.chunk_size <= 8000 or not 0 <= self.chunk_overlap < self.chunk_size:
            raise ValueError('Use chunk_size 100..8000 and overlap smaller than chunk_size.')
        if not isinstance(self.model, str) or not self.model.strip():
            raise ValueError('Model name must be a nonempty string.')
        if not all(isinstance(v, str) for v in (self.document_prefix, self.query_prefix)):
            raise ValueError('Document and query prefixes must be strings.')

    def profile(self):
        return {'provider': self.provider, 'model': self.model, 'dimensions': self.dimensions, 'document_prefix': self.document_prefix if self.provider == 'ollama' else None, 'query_prefix': self.query_prefix if self.provider == 'ollama' else None, 'chunk_size': self.chunk_size, 'chunk_overlap': self.chunk_overlap, 'splitter': 'recursive-character-v1', 'distance': 'COSINE'}

def digest(value: str | bytes) -> str:
    return hashlib.sha256(value.encode() if isinstance(value, str) else value).hexdigest()

def manifest(path: Path):
    items = json.loads(path.read_text())
    if not isinstance(items, list) or not items:
        raise ValueError('The source manifest must be a nonempty JSON array.')
    seen = set()
    for item in items:
        name = item.get('id', '')
        if not re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9_-]{0,99}', name) or name in seen:
            raise ValueError('Source IDs must be unique simple filenames (letters, numbers, - or _).')
        seen.add(name)
        url = urlparse(item['url'])
        if url.scheme != 'https' or url.hostname != 'docs.oracle.com' or not url.path.endswith('.pdf'):
            raise ValueError('This demo downloads HTTPS PDF URLs from docs.oracle.com only.')
    return items

class PdfLinks(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = set()

    def handle_starttag(self, tag, attrs):
        if tag == 'a':
            for key, value in attrs:
                if key == 'href' and value and urlparse(value).path.lower().endswith('.pdf'):
                    self.links.add(urljoin(BOOKS, value))

def catalog(output: Path):
    """Discover directly linked PDFs; never download an entire bookshelf implicitly."""
    with urlopen(Request(BOOKS, headers={'User-Agent': 'Oracle-JSON-RAG-Demo/1.0'}), timeout=30, context=TLS_CONTEXT) as r:
        html = r.read().decode('utf-8')
    parser = PdfLinks()
    parser.feed(html)
    sources = []
    for url in sorted(parser.links):
        p = urlparse(url)
        if p.hostname == 'docs.oracle.com' and '/oracle-database/26/' in p.path:
            stem = Path(p.path).stem
            sources.append({'id': f'{stem[:80]}-{digest(url)[:8]}', 'title': stem, 'url': url})
    if not sources:
        raise ValueError('No direct PDF links found. Add PDF URLs to sources.json manually.')
    output.write_text(json.dumps(sources, indent=2) + '\n')
    print(f'Discovered {len(sources)} PDF links in {output}. Review the manifest before downloading.')

def download(sources, *, refresh=False):
    folder = DATA / 'pdfs'
    folder.mkdir(parents=True, exist_ok=True)
    for source in sources:
        dest = folder / f"{source['id']}.pdf"
        if dest.exists() and not refresh:
            print(f'Already downloaded: {source["id"]}', flush=True)
            continue
        part = dest.with_suffix('.pdf.part')
        try:
            with urlopen(Request(source['url'], headers={'User-Agent': 'Oracle-JSON-RAG-Demo/1.0'}), timeout=60, context=TLS_CONTEXT) as r, part.open('wb') as f:
                total = 0
                while block := r.read(1024 * 1024):
                    total += len(block)
                    if total > 128 * 1024 * 1024:
                        raise ValueError('PDF exceeds this demo\'s 128 MiB per-file limit.')
                    f.write(block)
            with part.open('rb') as f:
                if f.read(5) != b'%PDF-':
                    raise ValueError(f'The response for {source["id"]} is not a PDF.')
            part.replace(dest)
            print(f'Downloaded: {source["id"]} ({total:,} bytes)', flush=True)
        finally:
            part.unlink(missing_ok=True)

def pdf_chunks(path: Path, source: dict, cfg: Settings, max_pages=None) -> Iterator[dict]:
    reader = PdfReader(path)
    file_hash = digest(path.read_bytes())
    splitter = RecursiveCharacterTextSplitter(chunk_size=cfg.chunk_size, chunk_overlap=cfg.chunk_overlap)
    profile = cfg.profile()
    chunking_hash = digest(json.dumps(profile, sort_keys=True))
    labels = reader.page_labels
    for page_index, page in enumerate(reader.pages):
        if max_pages is not None and page_index >= max_pages:
            break
        text = (page.extract_text() or '').replace('\x00', '').strip()
        if not text:
            continue
        for number, piece in enumerate(splitter.split_text(text)):
            chunk_id = digest(f'{source["id"]}:{file_hash}:{page_index}:{number}:{chunking_hash}:{piece}')
            yield {'chunk_id': chunk_id, 'document_id': source['id'], 'title': source.get('title', source['id']),
                   'source_url': source['url'], 'page': page_index + 1, 'page_label': labels[page_index],
                   'chunk_number': number + 1, 'source_sha256': file_hash, 'text': piece,
                   'embedding_profile': profile}

def prepare(sources, cfg, max_pages=None):
    if max_pages is not None and max_pages < 1:
        raise ValueError('max-pages must be positive.')
    DATA.mkdir(parents=True, exist_ok=True)
    part = CHUNKS.with_suffix('.ndjson.part')
    count = 0
    try:
        with part.open('w', encoding='utf-8') as out:
            for source in sources:
                pdf = DATA / 'pdfs' / f"{source['id']}.pdf"
                if not pdf.is_file():
                    raise ValueError(f'Missing PDF for {source["id"]}; run download first.')
                before = count
                for chunk in pdf_chunks(pdf, source, cfg, max_pages):
                    line = json.dumps(chunk, ensure_ascii=False)
                    if len(line.encode('utf-8')) > 32767:
                        raise ValueError('Prepared NDJSON line exceeds the SQL file reader limit (32767 bytes). '
                                         'Reduce chunk_size in preparation.json and prepare again.')
                    out.write(line + '\n')
                    count += 1
                print(f'{source["id"]}: {count - before} chunks', flush=True)
        if not count:
            raise ValueError('No extractable PDF text. Scanned PDFs require OCR first.')
        part.replace(CHUNKS)
    finally:
        part.unlink(missing_ok=True)
    print(f'Prepared {count} chunks. No embeddings have been generated.')

def settings_from_file(path: Path) -> Settings:
    """Read the intended profile locally; preparation never connects to Oracle.

    Model fields are metadata for the subsequent SQL embedding step. Keeping
    the profile unchanged preserves existing chunk IDs and resume behavior.
    """
    profile = json.loads(path.read_text(encoding='utf-8'))
    required = {'provider', 'model', 'dimensions', 'document_prefix', 'query_prefix',
                'chunk_size', 'chunk_overlap', 'splitter', 'distance'}
    if not isinstance(profile, dict) or set(profile) != required:
        raise ValueError('Preparation config must contain exactly: ' + ', '.join(sorted(required)))
    if profile['splitter'] != 'recursive-character-v1' or profile['distance'] != 'COSINE':
        raise ValueError('Preparation requires recursive-character-v1 splitting and COSINE distance.')
    cfg = Settings(**{k: profile[k] for k in required - {'splitter', 'distance'}})
    if cfg.profile() != profile:
        raise ValueError('Invalid preparation profile.')
    return cfg

def main(argv=None):
    load_dotenv(ROOT / '.env')
    parser = argparse.ArgumentParser(
        description='Download PDFs and prepare JSON chunks without a database connection. SQL scripts handle embeddings, indexing and RAG.')
    sub = parser.add_subparsers(dest='command', required=True)
    cat = sub.add_parser('catalog', help='Discover PDF links without downloading them')
    cat.add_argument('--output', type=Path, default=ROOT / 'sources-all.json')
    dl = sub.add_parser('download', help='Download PDFs listed in the source manifest')
    dl.add_argument('--manifest', type=Path, default=ROOT / 'sources.json')
    dl.add_argument('--refresh', action='store_true')
    prep = sub.add_parser('prepare', help='Read a local preparation profile and prepare NDJSON; no database or model calls')
    prep.add_argument('--manifest', type=Path, default=ROOT / 'sources.json')
    prep.add_argument('--max-pages', type=int)
    prep.add_argument('--config', type=Path, default=PREPARATION_CONFIG,
                      help='Local JSON preparation profile (default: preparation.json beside this script)')
    args = parser.parse_args(argv)
    if args.command == 'catalog':
        catalog(args.output)
    elif args.command == 'download':
        download(manifest(args.manifest), refresh=args.refresh)
    else:
        if args.max_pages is not None and args.max_pages < 1:
            parser.error('--max-pages must be positive')
        cfg = settings_from_file(args.config)
        prepare(manifest(args.manifest), cfg, args.max_pages)

if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError) as exc:
        print(f'Error: {exc}', file=sys.stderr)
        sys.exit(1)
