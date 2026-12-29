#!/usr/bin/env python3
# Fixed-point model of the frame-lock loop (design study; not part of the deliverable).
import math, sys
def sat(x, lim): return max(-lim, min(lim, x))

class Loop:
    def __init__(s, GS=0, TRIM_MAX=90112, SLEW=4096, KF_SH=6, KI_SH=2):
        s.GS=GS; s.TM=TRIM_MAX*8; s.SL=SLEW*8
        s.KF_SH=KF_SH+GS; s.KAPPA_SH=3; s.TGT_SH=7
        s.u=0   # u_fx (b-steps * 8)
        s.e_prev=0
        s.tout_nom=0; s.nom_valid=0
        s.free=1; s.q=0; s.lockcnt=0; s.locked=0; s.u0prev=1
    def step(s, ph, tout, tin_last, tin_prev, target, in_ok):
        tin_sum=tin_last+tin_prev
        tin_avg=tin_sum>>1
        e=ph-target
        half=tin_avg>>1
        if e>=half: e-=tin_avg
        elif e<-half: e+=tin_avg
        e2=e+s.e_prev; s.e_prev=e
        fd2=2*tout - tin_sum
        # nominal capture
        if s.free:
            if s.u==0 and s.u0prev:
                s.tout_nom=tout; s.nom_valid=1
            s.u0prev=(s.u==0)
            fdn=2*s.tout_nom - tin_sum
            ok = in_ok and s.nom_valid and abs(fdn)<= (s.tout_nom>>7)
            s.q = s.q+1 if ok else 0
            # ramp to zero
            if s.u>0: s.u=max(0,s.u-s.SL)
            elif s.u<0: s.u=min(0,s.u+s.SL)
            if s.q>=8 and s.u==0:
                s.free=0; s.lockcnt=0; s.locked=0
        else:
            fdn=2*s.tout_nom - tin_sum
            if (not in_ok) or abs(fdn)>(s.tout_nom>>7)+(s.tout_nom>>8):
                s.free=1; s.q=0; s.locked=0; s.u0prev=0
            else:
                tgt=-(e2>>s.KAPPA_SH)
                lim=s.tout_nom>>s.TGT_SH
                tgt=sat(tgt,lim)
                dmax=s.SL>>s.KF_SH
                d=sat(fd2-tgt,dmax)<<s.KF_SH
                d=sat(d,s.SL)
                s.u=sat(s.u+d,s.TM)
                lw=s.tout_nom>>7   # |e2| window (e2 = 2*avg)
                if abs(e2)<=lw:
                    s.lockcnt=min(s.lockcnt+1,255)
                    if s.lockcnt>=16: s.locked=1
                elif abs(e2)>2*lw: s.lockcnt=0; s.locked=0
        return s.u

def run(f28, fpix_nom, Nf, a, bn, M_unused, Lin, target_frac, ph0_frac, nframes=400, S=1, GS=0, jitter=False, verbose=False):
    c=524288
    k_ratio=lambda u:(a+(bn+u)/c)/(a+bn/c)
    Tout0=(Nf/S)*f28/fpix_nom
    # input strobe generator: periods list Lin (ticks per frame, in full-size ticks), scaled by 1/S
    Tin_seq=[x/S for x in Lin]
    # event simulation
    t_o=0.0
    # initial: place first out strobe so that ph0
    Tin_mean=sum(Tin_seq)/len(Tin_seq)
    tin_times=[]; t=0.0; i=0
    while t< (nframes+10)*Tout0*1.5 + 10*Tin_mean:
        tin_times.append(t); t+=Tin_seq[i%len(Tin_seq)]; i+=1
    # first out strobe placed ph0_frac*Tin_mean after in strobe #3
    t_o=tin_times[3]+ph0_frac*Tin_mean
    L=Loop(GS=GS)
    L.free=1
    target=int(target_frac*Tin_mean)
    u_applied=0
    hist=[]
    prev_to=None
    import bisect
    for n in range(nframes):
        to=int(t_o)
        j=bisect.bisect_right(tin_times,to)-1
        ph=to-int(tin_times[j])
        tin_last=int(tin_times[j])-int(tin_times[j-1]); tin_prev=int(tin_times[j-1])-int(tin_times[j-2])
        if prev_to is not None:
            tout=to-prev_to
            u=L.step(ph,tout,tin_last,tin_prev,target,True)
            u_applied=int(round(u/8))
            hist.append((n,ph,tout,u_applied,L.free,L.locked))
        prev_to=to
        # next out strobe: period depends on applied trim (applied right after strobe)
        t_o += Tout0/k_ratio(u_applied)
    return L,hist,Tin_mean,Tout0

if __name__=="__main__":
    f28=28375160.0
    # PAL 27 MHz mode 0, input 313-line frames
    a,bn=34,293601
    L,h,Tin,To=run(f28,27e6,540000,a,bn,0,[313*1816],0.3,0.6,nframes=300)
    for r in h[::10]: print(r)
    print("Tin",Tin,"Tout0",To)
