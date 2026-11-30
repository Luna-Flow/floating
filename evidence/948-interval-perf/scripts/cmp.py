import csv,sys,collections
def load(tag):
    r={}
    for p in (24,53,113,256,1024,8192):
        for l in open('res-%s/ivl-%d.csv'%(tag,p)):
            if l.startswith('#') or l.startswith('op,'): continue
            a=l.rstrip('\n').split(','); n=len(a)
            op=','.join(a[:n-7]); cls=a[n-7]
            r[(op,cls,p)]=(int(a[n-5]),int(a[n-4]),int(a[n-3]),a[n-1])
    return r
old=load('old'); new=load('new')
def fmt(n):
    if n>=1e9: return '%.2fG'%(n/1e9)
    if n>=1e6: return '%.2fM'%(n/1e6)
    if n>=1e3: return '%.1fk'%(n/1e3)
    return str(n)
def row(op,cls,ps):
    out=[]
    for p in ps:
        o=old.get((op,cls,p)); n=new.get((op,cls,p))
        if not o or not n: out.append('-'); continue
        out.append('%s -> %s (%.2f) / %d -> %d'%(fmt(o[0]),fmt(n[0]),n[0]/max(o[0],1),o[1],n[1]))
    return out
if __name__=='__main__':
    # tag check: results equal
    bad=[k for k in old if k in new and old[k][3]!=new[k][3]]
    print('result tag differences:',len(bad),bad[:5])
    for spec in sys.argv[1:]:
        op,cls=spec.split('@')
        print(op,cls,' | '.join(row(op,cls,(53,256,1024,8192))))
