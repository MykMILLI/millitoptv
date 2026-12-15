# Class builder format (Study import)

Workflow: put these in a folder as course.md, lessons/NN.md, exams.md, capstone.md; run `python3 build.py`
(writes pack.json and prints word counts); validate with buildImport; import via Drive > Library > Import a finished class.

Professional (adult) minimums per lesson: notes >= 1000 words, reading >= 1500, >= 8 quiz questions covering every
objective with mixed types, >= 2 discussion prompts, rubric >= 3 criteria, a lab or homework with rubric, >= 3 objectives
(>= 60% higher-order verbs: configure, apply, diagnose, evaluate, design...). Exams: >= 25 questions each, objective refs
like L3.2. Capstone: rubric >= 3 criteria. Avoid the words: placeholder, TODO, lorem ipsum, "as an AI".
Table cells are split on "|" - never put "|" inside a table row.
See lesson-example.md (lesson), course.md, capstone.md for the exact layout; exams use "## midterm" / "## final" and
"### Q <choice|truefalse|short> L<lesson>.<objective>" with a) b) c) d), "answer:", "why:".
Validate: node -e "import('./mavae-import.mjs').then(m=>{const p=JSON.parse(require('fs').readFileSync('classes/X.json','utf8'));console.log(m.buildImport(p,{householdId:'h',email:'a@b.c'}).verdict)})"
