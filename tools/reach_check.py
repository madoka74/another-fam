# reachMouth 고리만 옮긴 셈: 시작 어긋난 각·거리마다 다섯 번 안에 닿는지 (입은 몸 앞 ml, 걸음은 목표에 꼭 닿는다고 봄)
import numpy as np, sys
def ad(a,b): return (a-b+np.pi)%(2*np.pi)-np.pi
def run(g,ml,vl,dy,fix=False,tol=.035):
    xz=np.zeros(2); yaw=0.; t=vl*np.array([np.sin(dy),np.cos(dy)])
    # 처음 보기(face): startA 안이면 안 돎, 아니면 doneA 까지 돎
    tolA=np.arctan2(.06*max(.6,g),max(vl,.05)); start=max(.45,tolA*2.2); done=max(.1,tolA)
    if abs(dy)>=start: yaw=dy-np.sign(dy)*done
    for n in range(6):
        f=np.array([np.sin(yaw),np.cos(yaw)]); m=f*ml; e=t-xz-m
        if np.hypot(*e)<=tol: return n,np.hypot(*e)
        if n==5: break
        v=t-xz; L=np.hypot(*v)
        if ml>.03 and L>.03:
            dA=ad(np.arctan2(*v),yaw)
            if abs(dA)*ml>tol*.6 and (fix or abs(dA)<.8): yaw+=dA; continue
            G=m/ml*(L-ml)
        else: G=e
        l=np.hypot(*G)
        if l<.01: continue
        a=ad(np.arctan2(*G),yaw)
        if l>=.05*max(.7,g) and not(abs(a)>2.4 and l<.15) and abs(a)>.35: yaw+=a
        xz=xz+G
    return 9,np.hypot(*e)
if __name__=="__main__":
    rng=np.random.default_rng(1)
    for nm,g,ml in (("말티즈 120",.71,.09),("샴 120",.78,.09),("페르시안 120",.78,.085),("코카 120",1.05,.14),("닥스 120",.93,.14),("샴 어른",1.,.13),("코카 어른",1.55,.225)):
        for fix in (0,1):
            r=[run(g,ml,ml+rng.uniform(-.12,.12) if ml+0>.12 else rng.uniform(.0,ml+.12),rng.uniform(-np.pi,np.pi),fix) for _ in range(20000)]
            b=[e for n,e in r if n==9]; print(nm,"고친 뒤" if fix else "지금","막힘 %.1f%%"%(100*len(b)/len(r)),"어긋남 %.1f~%.1f cm"%(min(b)*100,max(b)*100) if b else "")
