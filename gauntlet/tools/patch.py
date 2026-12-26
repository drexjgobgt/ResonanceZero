# Emits a small Luau chunk that turns a Studio stash into your local file by sending only changed lines.
# usage: py -3 patch.py <old.lua> <new.lua> <ModuleName> <fromTag> <newTag> [--install] > chunk.lua
#   old.lua must equal the source of stash <fromTag>_<ModuleName>. Paste the output verbatim into execute_luau (Edit).
# A new module that has no stash yet: use tools/stage.py instead.
import sys, difflib
a = [x for x in sys.argv[1:] if not x.startswith('--')]
old, new, name, frm, tag = a[:5]
rd = lambda p: open(p, 'rb').read().decode('utf-8').replace('\r\n', '\n')
o, n = rd(old), rd(new)
x = 0
for c in n.encode('utf-8'): x = (x * 31 + c) % 1000000007
ol, nl = o.split('\n'), n.split('\n')
hs = []
for op, i1, i2, j1, j2 in difflib.SequenceMatcher(None, ol, nl, autojunk=False).get_opcodes():
    if op == 'equal': continue
    if j2 == j1: hs.append('{%d,%d}' % (i1 + 1, i2 - i1)); continue
    t = '\n'.join(nl[j1:j2]); k = 0
    while (']' + '=' * k + ']') in t or t.endswith(']' + '=' * k): k += 1
    hs.append('{%d,%d,[%s[\n%s]%s]}' % (i1 + 1, i2 - i1, '=' * k, t, '=' * k))
sys.stdout.reconfigure(encoding='utf-8', newline='\n')
print('local U=require(game.ServerStorage.RZ_Gauntlet.Use:Clone())')
print('local r=U.patch("%s","%s","%s",{\n%s\n},%d)' % (name, frm, tag, ',\n'.join(hs), x))
print(('return r.." | "..U.install("%s",{"%s"})' % (tag, name)) if '--install' in sys.argv else 'return r')
