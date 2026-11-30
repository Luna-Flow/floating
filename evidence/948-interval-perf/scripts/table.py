import cmp
def fmt(n):
    if n>=1e9: return '%.2fG'%(n/1e9)
    if n>=1e6: return '%.2fM'%(n/1e6)
    if n>=1e3: return '%.1fk'%(n/1e3)
    return str(n)
groups=[
 ('R5 one directed evaluation of a point root',[('pown_rev(3)','wide'),('pown_rev(100)','unit'),('pown_rev(-3)','neg'),('cosh_rev','thin'),('cosh_rev(x=wide)','thin')]),
 ('R1 one enclosure per distinct end in sin_rev and cos_rev',[('sin_rev(x=wide)','unit'),('cos_rev(x=wide)','unit'),('sin_rev(x=wide)','wide'),('tan_rev(x=wide)','wide')]),
 ('R6 critical indices by integer division',[('sin','large'),('sin','wide'),('cos','zero'),('tan','large'),('tan','wide'),('sin','pt')]),
 ('R2 pow: two evaluations for eight',[('pow','wide*wide'),('pow','pt*pt'),('pow','thin*thin'),('pow','zlo*wide'),('pow','zero*int3'),('pow','wide*half'),('pow','neg*int3')]),
 ('R3 enclosures of an end computed once',[('pow_rev1(x=wide)','pt*pt'),('pow_rev2(x=wide)','thin*thin'),('atan2_rev2(x=wide)','zero*wide'),('atan2_rev1(x=wide)','neg*wide'),('pow_rev1','wide*unit'),('atan2_rev1','wide*unit')]),
 ('R7 to_string from one conversion',[('to_string','pt'),('to_string','wide'),('to_string','zero'),('to_string','huge')]),
 ('control: not on a changed path',[('exp','wide'),('ln','wide'),('atan','wide'),('add','wide*wide'),('mul','wide*wide'),('div','wide*wide'),('sqrt','wide'),('sin_rev','unit')]),
]
out=['| row | p | instructions before | after | ratio | allocations before | after |','|---|---|---|---|---|---|---|']
for title,rows in groups:
    out.append('| **%s** | | | | | | |'%title)
    for op,cls in rows:
        for p in (53,256,1024,8192):
            o=cmp.old.get((op,cls,p)); n=cmp.new.get((op,cls,p))
            if not o or not n: continue
            out.append('| %s %s | %d | %s | %s | %.2f | %d | %d |'%(op,cls,p,fmt(o[0]),fmt(n[0]),n[0]/max(o[0],1),o[1],n[1]))
open('evidence.md','w').write('\n'.join(out)+'\n')
print(len(out))
