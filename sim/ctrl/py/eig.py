import numpy as np
kappa=1/8
print("G      a=16G   |poles|  poles")
for G in [0.0120,0.0127,0.0155,0.0253,0.0313,0.0330]:
    a=16*G
    # state (e, e_prev, u)
    A=np.array([[1-8*kappa*G, -8*kappa*G, -G*(1-a)],
                [1,0,0],
                [8*kappa, 8*kappa, 1-a]])
    ev=np.linalg.eigvals(A)
    print("%.4f %.3f  %.4f  %s"%(G,a,max(abs(ev)),np.round(ev,4)))
