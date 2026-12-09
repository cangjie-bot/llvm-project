; RUN: opt -cj-simple-range-analysis -cj-simple-ra-max-exact-mag=4 -S < %s | FileCheck %s

; The exactness budget is lowered from 2^51 to 4 so that the refusal arms need
; only a few instructions: a chain accumulating >= 4 of constant magnitude is
; not provably exact, so it must be neither folded nor used to relocate a
; comparison bound. The accept arms are covered by simple-range-analysis3/4.ll.

define double @chain_mag_refused(i32 %n) {
entry:
  %s = sitofp i32 %n to double
  %t1 = fadd double %s, 4.000000e+00
  %t2 = fadd double %t1, 1.000000e+00
  %c1 = fcmp ogt double %t2, 1.000000e+01
  br i1 %c1, label %inner, label %exit
inner:
  %c2 = fcmp olt double %t2, 1.000000e+00
  br i1 %c2, label %proj, label %exit
proj:
  ret double 1.000000e+00
exit:
  ret double 3.000000e+00
}
; Without the magnitude check the two conditions look disjoint (s > 5 above,
; s < -4 below) and the inner branch would be rewired through .split.
; CHECK-LABEL: @chain_mag_refused(
; CHECK: %t1 = fadd double %s, 4.000000e+00
; CHECK-NEXT: %t2 = fadd double %t1, 1.000000e+00
; CHECK: br i1 %c1, label %inner, label %exit
; CHECK-NOT: .split
