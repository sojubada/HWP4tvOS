import re, sys, collections
path = sys.argv[1]
rows = []
for raw in open(path, encoding='utf-8'):
    line = re.sub(r'<!--.*?-->', '', raw).strip()
    if not line.startswith('|'):
        continue
    cells = [c.strip() for c in line.strip('|').split('|')]
    cells = [c for c in cells]
    while cells and cells[-1] == '':
        cells.pop()
    if len(cells) < 3:
        continue
    fid = re.sub(r'\*+|`', '', cells[0]).strip()
    if not re.fullmatch(r'[A-Z]{2}-\d{1,3}[a-z]?', fid):
        continue
    stage = re.sub(r'\*+', '', cells[-1]).strip()
    rows.append((fid, stage))
ids = [r[0] for r in rows]
dup = sorted(k for k, v in collections.Counter(ids).items() if v > 1)
x = [r for r in rows if r[1] == 'X군']
y = [r for r in rows if r[1] == 'Y군']
num = collections.Counter(); other = []
for fid, st in rows:
    if st in ('X군', 'Y군'): continue
    if re.fullmatch(r'\d', st): num[int(st)] += 1
    else: other.append((fid, st))
den = len(rows) - len(x); numer = den - len(y)
print(f'ID 행        {len(rows)}')
print(f'중복 ID      {dup if dup else "없음"}')
print(f'X군          {len(x)}  {[r[0] for r in x]}')
print(f'Y군          {len(y)}')
print(f'단계 칸 이상 {other if other else "없음"}')
print(f'분모 = {len(rows)} - {len(x)} = {den}')
print(f'분자 = {den} - {len(y)} = {numer}')
print('단계별      ' + ' · '.join(f'{s}:{num[s]}' for s in sorted(num)))
print(f'단계 합     {sum(num.values())}   (분자 일치: {sum(num.values())==numer})')
print(f'커버리지    {numer}/{den} = {numer/den*100:.1f}%')
# group tally
g = collections.Counter(f[:2] for f in ids)
print('군별        ' + ' · '.join(f'{k}:{v}' for k, v in sorted(g.items())))

# CI 에서 쓰므로 어긋나면 반드시 실패해야 한다. 찍어 놓고 0 으로 끝나면
# 사람이 센 숫자를 믿지 않겠다는 목적 자체가 없어진다.
problems = []
if dup:
    problems.append(f'중복 ID {dup}')
if other:
    problems.append(f'단계 칸 이상 {other}')
if sum(num.values()) != numer:
    problems.append(f'단계 합 {sum(num.values())} != 분자 {numer}')
if problems:
    print('\n원장 정합성 실패:', file=sys.stderr)
    for problem in problems:
        print(f'  - {problem}', file=sys.stderr)
    sys.exit(1)
