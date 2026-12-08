; RUN: opt -cj-simple-range-analysis -S < %s | FileCheck %s

; Folding a strict-FP FAdd/FSub chain into one fadd is only exact when the
; base is integer-valued and every partial sum is representable.

; Fractional base: (x + 1e9) - 1e9 must not become exactly x.
define double @fdiv_fold_refused(double %d) {
entry:
  %div = fdiv double 1.000000e+00, %d
  %t1 = fadd double %div, 1.000000e+09
  %t2 = fsub double %t1, 1.000000e+09
  ret double %t2
}
; CHECK-LABEL: @fdiv_fold_refused(
; CHECK: %t2 = fsub double %t1, 1.000000e+09

; Proven integer base: the chain folds into a single fadd.
define double @sitofp_fold_exact(i32 %n) {
entry:
  %s = sitofp i32 %n to double
  %t1 = fadd double %s, 5.000000e+00
  %t2 = fsub double %t1, 3.000000e+00
  ret double %t2
}
; CHECK-LABEL: @sitofp_fold_exact(
; CHECK: [[F:%.*]] = fadd double %s, 2.000000e+00
; CHECK-NEXT: ret double [[F]]

; Out-of-int32 constant with a provable sitofp root: the constant is the only
; refusal reason, so a wrongly accepted constant would fold the chain.
define double @fadd_chain_badconst_fold_refused(i32 %n) {
entry:
  %s = sitofp i32 %n to double
  %t1 = fadd double %s, 1.000000e+10
  %t2 = fadd double %t1, 2.000000e+00
  ret double %t2
}
; CHECK-LABEL: @fadd_chain_badconst_fold_refused(
; CHECK: %t2 = fadd double %t1, 2.000000e+00

; Phi with an unprovable incoming edge: nothing folds through it.
define double @phi_unprovable_fold_refused(i32 %n, double %d, i1 %c) {
entry:
  %x = sitofp i32 %n to double
  %dv = fdiv double 1.000000e+00, %d
  br i1 %c, label %l1, label %l2
l1:
  br label %merge
l2:
  br label %merge
merge:
  %p = phi double [ %x, %l1 ], [ %dv, %l2 ]
  %t1 = fadd double %p, 2.000000e+00
  %t2 = fsub double %t1, 3.000000e+00
  ret double %t2
}
; CHECK-LABEL: @phi_unprovable_fold_refused(
; CHECK: %t2 = fsub double %t1, 3.000000e+00

; A zero folded diff is never rebuilt: the ledger cannot represent -0.0 and
; cannot tell a sign-preserving zero constant from cancelling ones.
define double @zero_diff_not_folded(i32 %n, i1 %c) {
entry:
  %s = sitofp i32 %n to double
  %z1 = fsub double %s, 0.000000e+00
  %c1 = fadd double %s, 1.000000e+09
  %z2 = fsub double %c1, 1.000000e+09
  br i1 %c, label %l1, label %l2
l1:
  br label %merge
l2:
  br label %merge
merge:
  %p = phi double [ 0.000000e+00, %l1 ], [ -0.000000e+00, %l2 ]
  %z3 = fsub double %p, 0.000000e+00
  %r1 = fadd double %z1, %z2
  %r2 = fadd double %r1, %z3
  ret double %r2
}
; CHECK-LABEL: @zero_diff_not_folded(
; CHECK: %z1 = fsub double %s, 0.000000e+00
; CHECK: %z2 = fsub double [[C1:%.*]], 1.000000e+09
; CHECK: %z3 = fsub double %p, 0.000000e+00
