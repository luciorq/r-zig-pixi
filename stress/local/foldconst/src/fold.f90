! foldconst (b15-stress F37): PARAMETERs whose values need a math
! function (atan, acos, log, exp, a real power) at compile time, in
! real(4) and real(8). flang folds them on linux and Windows; flang-zig
! 23.1.5 build 0's macOS builds stopped at each one: "Value of named
! constant ... cannot be computed as a constant value" (F-flang-fold).
! flang-zig 23.1.5 build 1 folds them on macOS too (b16 T1).
subroutine foldf90(r4, r8)
  implicit none
  double precision, intent(out) :: r4(5), r8(5)
  real(4), parameter :: pi4 = 4.0_4*atan(1.0_4)
  real(4), parameter :: ac4 = acos(-0.5_4)
  real(4), parameter :: lg4 = log(2.0_4)
  real(4), parameter :: ex4 = exp(1.0_4)
  real(4), parameter :: pw4 = 2.0_4**(-52.5_4)
  real(8), parameter :: pi8 = 4.0_8*atan(1.0_8)
  real(8), parameter :: ac8 = acos(-0.5_8)
  real(8), parameter :: lg8 = log(2.0_8)
  real(8), parameter :: ex8 = exp(1.0_8)
  real(8), parameter :: pw8 = 2.0_8**(-52.5_8)
  r4 = [real(pi4, 8), real(ac4, 8), real(lg4, 8), real(ex4, 8), real(pw4, 8)]
  r8 = [pi8, ac8, lg8, ex8, pw8]
end subroutine foldf90
