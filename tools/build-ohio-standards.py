"""Builds Mavae's verified Ohio Learning Standards catalog from the official
Ohio Department of Education and Workforce (DEW) files.

    python tools/build-ohio-standards.py            # downloads into .ohio-standards-cache/
    python tools/build-ohio-standards.py --offline  # uses the cached files

Writes tmp_remote_dashboard/server/data/ohio-standards/<subject>.json:
    { subject, title, year, url, files, note, standards: [{ code, grade, courses?, strand, topic?, text }] }

Codes and text are copied from the official documents, never written by hand:
- Mathematics (2017): DEW's Excel of every standard, plus its high school course grid.
- English Language Arts (2026 revision): DEW's Excel by grade level.
- Science (2018): the standards PDF (K-8 condensed content statements; high school course topics).
- Social Studies (K-8 revised July 2026; high school 2018): the PDFs. Ohio's social studies
  standards have no codes, only content statements numbered within each grade or course, so
  the catalog names them SS.<grade>.<number> (K-8) and SS.<course>.<number> (high school).

Needs: pip install openpyxl pdfplumber
"""
from __future__ import annotations

import json
import re
import sys
import unicodedata
import urllib.request
from pathlib import Path

import openpyxl
import pdfplumber

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / '.ohio-standards-cache'
OUT = ROOT / 'tmp_remote_dashboard' / 'server' / 'data' / 'ohio-standards'
B = 'https://education.ohio.gov/getattachment/Topics/Learning-in-Ohio/'
FILES = {
    'math.xlsx': B + 'Mathematics/Ohio-s-Learning-Standards-in-Mathematics/Revised-Math-Standards-in-Excel-on-5-9.xlsx.aspx?lang=en-US',
    'math-hs-courses.xlsx': B + 'Mathematics/Ohio-s-Learning-Standards-in-Mathematics/High-School-Mathematics-Standards-by-Course.xlsx.aspx?lang=en-US',
    'ela.xlsx': B + 'English-Language-Art/English-Language-Arts-Standards/2026-Ohio-s-Learning-Standards-for-English-Language-Arts-by-Grade-Level.xlsx.aspx?lang=en-US',
    'science.pdf': B + 'Science/Ohios-Learning-Standards-and-MC/SciFinalStandardsMC060719.pdf.aspx?lang=en-US',
    'social-k8.pdf': B + 'Social-Studies/Ohio-s-Learning-Standards-for-Social-Studies/Ohio-s-Learning-Standards-for-Social-Studies_K-8-7-2026.pdf.aspx?lang=en-US',
    'social-hs.pdf': B + 'Social-Studies/Ohio-s-Learning-Standards-for-Social-Studies/Ohio-s-Learning-Standards-for-Social-Studies_01-2019.pdf.aspx?lang=en-US',
}


def clean(text: str) -> str:
    t = unicodedata.normalize('NFKC', str(text or ''))
    t = t.replace('\ufffd', "'").replace('\u2019', "'").replace('\u2018', "'").replace('\u201c', '"').replace('\u201d', '"')
    t = t.replace('\u00a0', ' ').replace('\u202f', ' ')
    return re.sub(r'\s+', ' ', t).strip()


def fetch(offline: bool) -> None:
    CACHE.mkdir(exist_ok=True)
    for name, url in FILES.items():
        target = CACHE / name
        if offline and target.exists():
            continue
        req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0 (MILLITOP standards catalog)'})
        with urllib.request.urlopen(req, timeout=120) as r:
            target.write_bytes(r.read())
        print(f'downloaded {name} ({target.stat().st_size} bytes)')


def grade_of(code: str) -> str:
    head = code.split('.')[0]
    return head if head == 'K' or head.isdigit() else 'HS'


# ------------------------------------------------------------------ mathematics
MATH_COURSES = {'A1': 'Algebra 1', 'M1': 'Math 1', 'G': 'Geometry', 'M 2': 'Math 2', 'A 2': 'Algebra 2', 'M3': 'Math 3',
                'QR': 'Advanced Quantitative Reasoning', 'SP': 'Statistics and Probability', 'DSF': 'Data Science Foundations',
                'DM/CS': 'Discrete Math/Computer Science'}


def math() -> dict:
    grid = openpyxl.load_workbook(CACHE / 'math-hs-courses.xlsx', read_only=True).active
    rows = list(grid.iter_rows(values_only=True))
    header = [clean(h) if h else '' for h in rows[0]]
    courses: dict[str, list[str]] = {}
    for row in rows[1:]:
        code = clean(row[0]) if row[0] else ''
        if not re.match(r'^[A-Z]{1,2}\.[A-Z]{1,4}\.\d+$', code):
            continue
        courses[code] = [MATH_COURSES[h] for h, mark in zip(header, row) if h in MATH_COURSES and mark and clean(mark).upper().startswith('X')]  # Xa = part a only, X(+) = advanced
    ws = openpyxl.load_workbook(CACHE / 'math.xlsx', read_only=True).active
    out = []
    for row in ws.iter_rows(values_only=True):
        domain, code, cell = (row + (None, None, None))[:3]
        code = clean(code)
        if not re.match(r'^(?:K|\d|[A-Z])\.?[A-Z]{0,4}\.[A-Z]{1,4}\.\d+$|^(?:K|\d)\.[A-Z]{1,4}\.\d+$|^[A-Z]{1,2}\.[A-Z]{1,4}\.\d+$', code):
            continue
        cell = str(cell or '')
        cluster, _, rest = cell.partition('\n')
        # The Excel's symbol font comes through as other characters: the answer box and the cent sign.
        text = clean(rest or cluster).replace('\u00ff', '\u25a1').replace('\u20b5', '\u00a2')
        text = re.sub(rf'^{re.escape(code)}\s*', '', text)
        modeling = '\u2605' in text or '\u2605' in str(domain or '')
        text = clean(text.replace('\u2605', ''))
        item = {'code': code, 'grade': grade_of(code), 'strand': clean(domain).replace('\u2605', '').strip(), 'topic': clean(cluster) if rest else '', 'text': text}
        if modeling:
            item['modeling'] = True
        if item['grade'] == 'HS' and courses.get(code):
            item['courses'] = courses[code]
        out.append(item)
    return {'subject': 'math', 'title': "Ohio's Learning Standards for Mathematics", 'year': 2017,
            'url': 'https://education.ohio.gov/Topics/Learning-in-Ohio/Ohio-s-Learning-Standards-in-Mathematics/Ohio-s-Learning-Standards-in-Mathematics',
            'files': [FILES['math.xlsx'], FILES['math-hs-courses.xlsx']], 'standards': out}


# ------------------------------------------------------------------ English language arts
ELA_CODE = re.compile(r'^([A-Z]{1,3}\.(?:K|\d{1,2})\.\d+)\s+(.*)$')


def ela() -> dict:
    ws = openpyxl.load_workbook(CACHE / 'ela.xlsx', read_only=True)['All Grades']
    out = []
    grade_name = strand = ''
    for row in ws.iter_rows(min_row=3, values_only=True):
        g, s, cell = (row + (None, None, None))[:3]
        grade_name = clean(g) or grade_name
        strand = clean(s) or strand
        text = clean(cell)
        if not text:
            continue
        m = ELA_CODE.match(text)
        if m:
            code = m.group(1)
            out.append({'code': code, 'grade': grade_of(code.split('.', 1)[1]), 'strand': strand, 'text': m.group(2)})
        elif out and re.match(r'^[a-z]\.\s', text):
            out[-1]['text'] += ' ' + text
    for s in out:
        s['grade'] = s['code'].split('.')[1]
    return {'subject': 'ela', 'title': "Ohio's Learning Standards for English Language Arts (revised 2026)", 'year': 2026,
            'url': 'https://education.ohio.gov/Topics/Learning-in-Ohio/English-Language-Art/English-Language-Arts-Standards',
            'files': [FILES['ela.xlsx']],
            'note': 'Revised K-8 standards adopted 2026 (schools use them from 2027-28); grades 9-12 are unchanged from 2017.',
            'standards': out}


# ------------------------------------------------------------------ science
K8_SCI = r'(?:K|\d)\.(?:ESS|PS|LS)\.\d+'
HS_SCI = r'(?:PS|B|C|P|ENV|PG|AP)\.[A-Z]{1,3}\.\d+'
SCI_COURSES = {'PS': 'Physical Science', 'B': 'Biology', 'C': 'Chemistry', 'P': 'Physics', 'ENV': 'Environmental Science',
               'PG': 'Physical Geology', 'AP': 'Human Anatomy and Physiology'}
SCI_STRANDS = {'ESS': 'Earth and Space Science', 'PS': 'Physical Science', 'LS': 'Life Science'}


def science() -> dict:
    k8: dict[str, str] = {}
    hs_title: dict[str, str] = {}
    hs_detail: dict[str, str] = {}
    with pdfplumber.open(CACHE / 'science.pdf') as pdf:
        for i, page in enumerate(pdf.pages):
            if i < 206:
                for frac in (0.36, 0.5):
                    lines = (page.crop((0, 0, page.width * frac, page.height)).extract_text() or '').split('\n')
                    for j, line in enumerate(lines):
                        m = re.match(rf'^({K8_SCI}):\s*(.*)$', line.strip())
                        if not m or m.group(1) in k8:
                            continue
                        text, k = m.group(2).strip(), j + 1
                        while k < len(lines) and not text.endswith('.') and not re.match(rf'^{K8_SCI}:', lines[k].strip()) and len(text) < 500:
                            text += ' ' + lines[k].strip()
                            k += 1
                        if text.endswith('.') and len(text) > 15:
                            k8[m.group(1)] = clean(text.replace('- ', '-'))
            else:
                lines = (page.extract_text() or '').split('\n')
                for j, line in enumerate(lines):
                    m = re.match(rf'^({HS_SCI}):\s*(.*)$', line.strip())
                    if not m or len(re.findall(HS_SCI + ':', line)) > 1:
                        continue
                    code, title = m.group(1), m.group(2).strip()
                    first = clean(title.split('\ufffd')[0].split(' \u2013 ')[0])
                    if first and (code not in hs_title or len(first) < len(hs_title[code])):
                        hs_title[code] = first
                    text, k = title, j + 1
                    while k < len(lines) and not re.match(rf'^{HS_SCI}:', lines[k].strip()) and lines[k].strip() and not lines[k].isupper() and len(text) < 700:
                        text += ' ' + lines[k].strip()
                        k += 1
                    text = clean(text)
                    # Bulleted lines come from side-by-side tables and mix columns: keep only prose
                    # (whole sentences, not phrases from neighbouring cells run together).
                    text = text[:text.rfind('.') + 1] if '.' in text else ''
                    prose = len(re.findall(r'[a-z,] (?!Ohio|Earth|Newton|DNA|Sun)[A-Z][a-z]', text)) <= 1
                    if code not in hs_detail and '\ufffd' not in title and prose and not re.search('[\u2022\uf0a7\ufffd]', text) and len(text) > len(first) + 60:
                        hs_detail[code] = text
    out = [{'code': c, 'grade': grade_of(c), 'strand': SCI_STRANDS[c.split('.')[1]], 'text': t} for c, t in k8.items()]
    for code, title in hs_title.items():
        detail = hs_detail.get(code, '')
        if detail.lower().startswith(title.lower()):
            detail = detail[len(title):].strip()
        out.append({'code': code, 'grade': 'HS', 'courses': [SCI_COURSES[code.split('.')[0]]], 'strand': SCI_COURSES[code.split('.')[0]],
                    'topic': title, 'text': f'{title}. {detail}'.strip() if detail else title})
    return {'subject': 'science', 'title': "Ohio's Learning Standards for Science", 'year': 2018,
            'url': 'https://education.ohio.gov/Topics/Learning-in-Ohio/Science/Ohios-Learning-Standards-and-MC',
            'files': [FILES['science.pdf']], 'standards': out}


# ------------------------------------------------------------------ social studies
GRADES = {'Kindergarten': 'K', **{f'Grade {n}': str(n) for n in range(1, 9)}}
SS_COURSES = {'American History': 'AH', 'American Government': 'AG', 'Modern World History': 'MWH', 'World Geography': 'WG',
              'Contemporary World Issues': 'CWI', 'Economics and Financial Literacy': 'EFL', 'Financial Literacy': 'FL'}


def statements(lines, start_grade=None, courses=False):
    out, grade, strand, topic, current = [], start_grade, '', '', None
    for raw in lines:
        line = clean(raw)
        if not line or re.match(r"^\d+ \| Ohio's Learning Standards|^OHIO'S LEARNING STANDARDS", line):
            continue
        if not courses and line in GRADES:
            grade, current = GRADES[line], None
            continue
        if courses and line in SS_COURSES:
            grade, current, strand = SS_COURSES[line], None, line
            continue
        if line.startswith('Strand:'):
            strand, current = line.split(':', 1)[1].strip(), None
            continue
        if line.upper().startswith('TOPIC:'):
            topic, current = line.split(':', 1)[1].strip().title(), None
            continue
        if line.upper().startswith('CONTENT STATEMENTS') or line.startswith('Theme:'):
            current = None
            continue
        m = re.match(r'^(\d{1,2})\.\s+(.*)$', line)
        if m and grade:
            current = {'number': int(m.group(1)), 'grade': grade, 'strand': strand, 'topic': topic, 'text': m.group(2)}
            out.append(current)
        elif current and len(current['text']) < 900:
            current['text'] += ' ' + line
    return out


def social() -> dict:
    with pdfplumber.open(CACHE / 'social-k8.pdf') as pdf:
        lines = [l for p in pdf.pages for l in (p.extract_text() or '').split('\n')]
    k8 = statements(lines)
    with pdfplumber.open(CACHE / 'social-hs.pdf') as pdf:
        hs_lines = []
        for page in pdf.pages[29:]:
            for frac in ((0, 0.5), (0.5, 1)):
                part = page.crop((page.width * frac[0], 0, page.width * frac[1], page.height)).extract_text() or ''
                hs_lines += part.split('\n')
    hs = statements(hs_lines, courses=True)
    out, seen = [], set()
    for s in k8 + hs:
        code = f"SS.{s['grade']}.{s['number']}"
        if code in seen:
            continue
        seen.add(code)
        hs_course = next((name for name, abbr in SS_COURSES.items() if abbr == s['grade']), None)
        item = {'code': code, 'grade': 'HS' if hs_course else s['grade'], 'strand': s['strand'], 'topic': s['topic'], 'text': clean(s['text'])}
        if hs_course:
            item['courses'] = [hs_course]
        out.append(item)
    return {'subject': 'social', 'title': "Ohio's Learning Standards for Social Studies", 'year': 2026,
            'url': 'https://education.ohio.gov/Topics/Learning-in-Ohio/Social-Studies/Ohio-s-Learning-Standards-for-Social-Studies',
            'files': [FILES['social-k8.pdf'], FILES['social-hs.pdf']],
            'note': "Ohio's social studies standards are numbered content statements without official codes. "
                    'SS.<grade>.<n> is grade <grade> content statement <n> (K-8, revised July 2026); '
                    'SS.<course>.<n> is a high school course content statement (adopted 2018): '
                    + ', '.join(f'{v} = {k}' for k, v in SS_COURSES.items()) + '.',
            'standards': out}


def main() -> None:
    fetch('--offline' in sys.argv)
    OUT.mkdir(parents=True, exist_ok=True)
    for build in (math, ela, science, social):
        doc = build()
        (OUT / f"{doc['subject']}.json").write_text(json.dumps(doc, ensure_ascii=False, indent=1) + '\n', encoding='utf-8')
        by_grade: dict[str, int] = {}
        for s in doc['standards']:
            by_grade[s['grade']] = by_grade.get(s['grade'], 0) + 1
        print(f"{doc['subject']}: {len(doc['standards'])} standards {by_grade}")


if __name__ == '__main__':
    main()
