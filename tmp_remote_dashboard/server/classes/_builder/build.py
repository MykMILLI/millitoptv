#!/usr/bin/env python3
"""Builds the class pack JSON from lessons/*.md, exams.md, course.md.
Run: python3 build.py  -> writes pack.json and prints counts."""
import json, re, sys, glob, os

HERE = os.path.dirname(os.path.abspath(__file__))


def sections(text):
    """Split on '## Name' lines that are outside code fences."""
    out, name, buf, fence = {}, None, [], False
    order = []
    for line in text.split('\n'):
        if line.startswith('```'):
            fence = not fence
        m = re.match(r'^## (.+?)\s*$', line) if not fence else None
        if m:
            if name is not None:
                out[name] = '\n'.join(buf).strip('\n')
            name = m.group(1).strip().lower()
            order.append(name)
            buf = []
        else:
            buf.append(line)
    if name is not None:
        out[name] = '\n'.join(buf).strip('\n')
    return out


def bullets(block):
    return [re.sub(r'^\s*(?:[-*]|\d+[.)])\s+', '', l).strip() for l in block.split('\n') if re.match(r'^\s*(?:[-*]|\d+[.)])\s+', l)]


def table(block, n):
    rows = []
    for l in block.split('\n'):
        if not l.strip():
            continue
        parts = [p.strip() for p in l.split('|')]
        if len(parts) != n:
            raise SystemExit(f'bad row ({len(parts)} cols, want {n}): {l[:100]}')
        rows.append(parts)
    return rows


def parse_questions(block, resolve):
    qs = []
    chunks = re.split(r'^### Q\s+', block, flags=re.M)[1:]
    for ch in chunks:
        head, _, body = ch.partition('\n')
        hp = head.split()
        qtype, obj = hp[0], (hp[1] if len(hp) > 1 else '')
        lines = body.split('\n')
        prompt, choices, answer, why = [], [], '', ''
        mode = 'p'
        for l in lines:
            if re.match(r'^[a-f]\)\s', l) and mode in ('p', 'c'):
                mode = 'c'
                choices.append(l[3:].strip())
            elif l.startswith('answer:'):
                mode = 'a'
                answer = l[7:].strip()
            elif l.startswith('why:'):
                mode = 'w'
                why = l[4:].strip()
            elif mode == 'p':
                prompt.append(l)
            elif mode == 'w':
                why += ' ' + l.strip()
        q = {'type': qtype, 'prompt': '\n'.join(prompt).strip(), 'explanation': why.strip(), 'objective': resolve(obj)}
        if qtype == 'choice':
            idx = 'abcdef'.index(answer.strip().lower()[0])
            q['choices'] = choices
            q['answer'] = choices[idx]
        elif qtype == 'truefalse':
            q['answer'] = answer.strip().lower()
        else:
            q['answer'] = answer
        if not q['prompt'] or not q['answer']:
            raise SystemExit(f'bad question: {head}')
        qs.append(q)
    return qs


def main():
    course_md = open(f'{HERE}/course.md').read()
    cs = sections(course_md)
    title = re.match(r'# (.+)', course_md).group(1).strip()
    kv = {}
    for l in cs.get('meta', '').split('\n'):
        if ':' in l:
            k, v = l.split(':', 1)
            kv[k.strip()] = v.strip()
    pack = {
        'title': title, 'subject': kv.get('subject', title), 'description': cs['description'].strip(),
        'minutes': int(kv.get('minutes', 90)), 'extra_hours': int(kv.get('extra_hours', 0)),
        'prerequisites': bullets(cs.get('prerequisites', '')), 'credential': kv.get('credential', 'None'),
        'who_it_is_for': cs.get('who it is for', '').strip(),
        'outcomes': bullets(cs['outcomes']), 'assessment_plan': cs.get('assessment plan', '').strip(),
        'grading': [{'part': r[0], 'percent': int(r[1])} for r in table(cs['grading'], 2)],
        'sources': [{'title': r[0], 'url': r[1]} for r in table(cs.get('sources', ''), 2)] if cs.get('sources') else [],
        'source_note': kv.get('source_note', ''),
        'lessons': [],
    }
    lesson_objs = {}
    for path in sorted(glob.glob(f'{HERE}/lessons/*.md')):
        n = int(os.path.basename(path).split('.')[0])
        text = open(path).read()
        s = sections(text)
        ltitle = re.match(r'# (.+)', text).group(1).strip()
        unit = re.search(r'^unit:\s*(.+)$', text, re.M).group(1).strip()
        objs = bullets(s['objectives'])
        lesson_objs[n] = objs

        def resolve(o, objs=objs):
            if not o:
                return ''
            return objs[int(o) - 1]

        seq = [{'phase': r[0], 'minutes': int(r[1]), 'activity': r[2]} for r in table(s['sequence'], 3)]
        form = [{'check': r[0], 'when': r[1]} for r in table(s['formative'], 2)]
        rub = [dict(zip(['criterion', 'exemplary', 'proficient', 'developing', 'beginning'], r)) for r in table(s['rubric'], 5)]
        ev = []
        for r in table(s['evidence'], 2):
            ev.append({'objective': objs[int(r[0]) - 1], 'evidence': r[1]})
        hw_lines = s['homework'].split('\n')
        hw_title = hw_lines[0].split(':', 1)[1].strip()
        hw_points = int(hw_lines[1].split(':', 1)[1].strip())
        hw_text = '\n'.join(hw_lines[2:]).strip()
        hw_rubric = [dict(zip(['criterion', 'exemplary', 'proficient', 'developing', 'beginning'], r)) for r in table(s['homework rubric'], 5)]
        lesson = {
            'unit': unit, 'title': ltitle, 'objectives': objs,
            'plan': {
                'materials': bullets(s['materials']), 'sequence': seq, 'formative': form,
                'summative': {'task': s['task'].strip(), 'rubric': rub}, 'evidence': ev,
                'teaching_notes': s['notes'].strip(), 'sources': [],
            },
            'reading': {
                'title': ltitle, 'text': s['reading'].strip(), 'key_terms': bullets(s['key terms']),
                'references': bullets(s['references']),
            },
            'discussion': {
                'prompts': bullets(s['prompts']),
                'rubric': [{'criterion': r[0], 'description': r[1]} for r in table(s['discussion rubric'], 2)],
            },
            'lab': True,
            'quiz': {'title': f'Lesson {n} quiz: {ltitle}', 'questions': parse_questions(s['quiz'], resolve)},
            'homework': {'title': hw_title, 'points': hw_points, 'instructions': hw_text, 'rubric': hw_rubric},
        }
        pack['lessons'].append(lesson)

    def resolve_exam(o):
        m = re.match(r'L(\d+)\.(\d+)$', o)
        if not m:
            raise SystemExit(f'exam objective must look like L3.2, got {o!r}')
        return lesson_objs[int(m.group(1))][int(m.group(2)) - 1]

    ex = sections(open(f'{HERE}/exams.md').read())
    pack['exams'] = {
        'midterm': {'title': title + ': Midterm exam', 'questions': parse_questions(ex['midterm'], resolve_exam)},
        'final': {'title': title + ': Final exam', 'questions': parse_questions(ex['final'], resolve_exam)},
    }
    cap = sections(open(f'{HERE}/capstone.md').read())
    cap_head = open(f'{HERE}/capstone.md').read().split('\n')
    pack['capstone'] = {
        'title': re.match(r'# (.+)', open(f'{HERE}/capstone.md').read()).group(1).strip(),
        'points': 200, 'instructions': cap['instructions'].strip(),
        'rubric': [dict(zip(['criterion', 'exemplary', 'proficient', 'developing', 'beginning'], r)) for r in table(cap['rubric'], 5)],
    }
    json.dump(pack, open(f'{HERE}/pack.json', 'w'), indent=1, ensure_ascii=False)
    words = lambda t: len(re.findall(r'\S+', t))
    print('lessons', len(pack['lessons']))
    for i, l in enumerate(pack['lessons'], 1):
        print(i, l['title'][:50], 'notes', words(l['plan']['teaching_notes']), 'reading', words(l['reading']['text']), 'quiz', len(l['quiz']['questions']), 'prompts', len(l['discussion']['prompts']))
    print('midterm', len(pack['exams']['midterm']['questions']), 'final', len(pack['exams']['final']['questions']))


if __name__ == '__main__':
    main()
