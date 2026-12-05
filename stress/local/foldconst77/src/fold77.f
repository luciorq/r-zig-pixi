C     foldconst77 (b15-stress F37, R4-N5): the fixed-form spelling
C     of CRAN's QTLRel, LMest and fmri, PARAMETER statements with
C     DATAN, DACOS and a real power.
      SUBROUTINE FOLD77(V)
      DOUBLE PRECISION V(3), PI, AC, EPS
      PARAMETER (PI = 4.0D0*DATAN(1.0D0))
      PARAMETER (AC = DACOS(-1.0D0))
      PARAMETER (EPS = 0.1D0**300.0D0)
      V(1) = PI
      V(2) = AC
      V(3) = EPS
      END
