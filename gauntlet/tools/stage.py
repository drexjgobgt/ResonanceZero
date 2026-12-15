# Emits one Luau chunk (for execute_luau, Edit datamodel) that stages candidate modules in Studio.
# usage: py -3 stage.py <out.lua> <tag> <rel_under_src> <candidate_file> [<rel> <file> ...]
# For each module: copies the CURRENT Studio source to ServerStorage.RZ_Gauntlet.best_<Name> (only if no best_ stash
# exists yet), stores the candidate as ServerStorage.RZ_Gauntlet.<tag>_<Name>, installs the candidate into the live
# module, and verifies the installed hash. Swapping later is a cheap Source copy from the stashes.
import sys


def h(b):
    x = 0
    for c in b:
        x = (x * 31 + c) % 1000000007
    return x


def lit(s):
    lvl = 0
    while ('[' + '=' * lvl + '[') in s or (']' + '=' * lvl + ']') in s:
        lvl += 1
    return '[' + '=' * lvl + '[\n' + s + ']' + '=' * lvl + ']'


out, tag = sys.argv[1], sys.argv[2]
pairs = sys.argv[3:]
lines = [
    'local SES=game:GetService("ScriptEditorService")',
    'local SS=game:GetService("ServerStorage")',
    'local f=SS:FindFirstChild("RZ_Gauntlet") or Instance.new("Folder") f.Name="RZ_Gauntlet" f.Parent=SS',
    'local function H(s) s=s:gsub("\\r\\n","\\n") local x=0 for i=1,#s do x=(x*31+string.byte(s,i))%1000000007 end return x end',
    'local res={}',
]
for i in range(0, len(pairs), 2):
    rel, path = pairs[i], pairs[i + 1]
    src = open(path, encoding='utf-8').read().replace('\r\n', '\n')
    parts = rel.replace('.lua', '').split('/')
    getter = 'game:GetService("%s")' % parts[0] + ''.join(':WaitForChild("%s")' % p for p in parts[1:])
    name = parts[-1]
    lines.append(f'''do
 local m={getter}
 if not f:FindFirstChild("best_{name}") then local b=m:Clone() b.Name="best_{name}" b.Parent=f end
 local old=f:FindFirstChild("{tag}_{name}") if old then old:Destroy() end
 local src={lit(src)}
 local c=m:Clone() c.Name="{tag}_{name}" c.Parent=f
 SES:UpdateSourceAsync(c,function() return src end)
 SES:UpdateSourceAsync(m,function() return src end)
 table.insert(res,"{name} "..((H(m.Source)=={h(src.encode())} and H(c.Source)=={h(src.encode())}) and "ok" or "HASH MISMATCH"))
end''')
lines.append('return table.concat(res,"\\n")')
open(out, 'w', encoding='utf-8').write('\n'.join(lines))
print(out, sum(len(l) for l in lines), 'chars')
