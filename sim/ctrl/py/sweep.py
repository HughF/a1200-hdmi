import statistics, sys
from loopmodel import *
cases = [
 ("PAL313->mode0", 28375160.0, 27e6, 540000, 34, 293601, [313*1816]),
 ("PAL312->mode0", 28375160.0, 27e6, 540000, 34, 293601, [312*1816]),
 ("PALlace->mode0", 28375160.0, 27e6, 540000, 34, 293601, [313*1816,312*1816]),
 ("PAL313->mode2", 28375160.0, 74.25e6, 1485000, 35, 335544, [313*1816]),
 ("PAL313->mode4", 28375160.0, 148.5e6, 2970000, 35, 335544, [313*1816]),
 ("NTSC263->mode1", 28636360.0, 27e6*1.0, 450450, 34, 293601, [263*1820]),
 ("NTSC263->mode3", 28636360.0, 74.25e6, 1237500, 35, 335544, [263*1820]),
 ("NTSClace->mode5", 28636360.0, 148.5e6, 2475000, 35, 335544, [263*1820,262*1820]),
]
S=int(sys.argv[1]) if len(sys.argv)>1 else 1
GS={1:0,16:4}[S]
for name,f28,fp,Nf,a,bn,Lin in cases:
    res=[]
    for ph0 in [0.02,0.15,0.3,0.45,0.6,0.75,0.9,0.98]:
        L,h,Tin,To=run(f28,fp,Nf,a,bn,0,Lin,0.3,ph0,nframes=900,S=S,GS=GS)
        first_lock=next((r[0] for r in h if r[5]),None)
        tail=h[-100:]
        ph=[r[1] for r in tail]; 
        fe=(statistics.mean(r[2] for r in tail)-Tin)/Tin*1e6
        res.append((ph0,first_lock,statistics.pstdev(ph),fe, tail[-1][4]))
    print(name)
    for r in res: print("   ph0=%.2f lock@%s  phase std=%.2f ticks  freq err=%.2f ppm free=%d"%(r[0],r[1],r[2],r[3],r[4]))
