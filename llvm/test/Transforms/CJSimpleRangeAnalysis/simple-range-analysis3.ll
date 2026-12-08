; RUN: opt -cj-simple-range-analysis -S < %s | FileCheck %s

; Regression for https://gitcode.com/Cangjie/cangjie_compiler/issues/1278.
; The FP-to-integer jump model is sound only for provably integer-valued
; doubles; fractional values and the phi/chain proof arms must be refused.

; fdiv result: not integer-valued, branch wiring must stay untouched.
define double @fdiv_not_integer(double %d) {
entry:
  %div = fdiv double 1.000000e+00, %d
  %c1 = fcmp olt double %div, 1.000000e+00
  br i1 %c1, label %inner, label %exit
inner:
  %c2 = fcmp ogt double %div, 0.000000e+00
  br i1 %c2, label %proj, label %exit
proj:
  ret double 1.000000e+00
exit:
  ret double 3.000000e+00
}
; CHECK-LABEL: @fdiv_not_integer(
; CHECK: br i1 %c1, label %inner, label %exit

; sitofp of an i32 is integer-valued: the model applies and the inner condition
; is known false on the taken path, so the branch is rewired.
define double @sitofp_integer(i32 %n) {
entry:
  %x = sitofp i32 %n to double
  %c1 = fcmp olt double %x, 1.000000e+00
  br i1 %c1, label %inner, label %exit
inner:
  %c2 = fcmp ogt double %x, 0.000000e+00
  br i1 %c2, label %proj, label %else
proj:
  ret double 1.000000e+00
else:
  ret double 2.000000e+00
exit:
  ret double 3.000000e+00
}
; CHECK-LABEL: @sitofp_integer(
; CHECK: br i1 %c1, label %inner.split, label %exit
; CHECK: inner.split:
; CHECK-NEXT: br label %else

; Every phi edge is provable (FAdd/FSub over a sitofp root): modeled.
define double @phi_edges_provable(i32 %n, i1 %c) {
entry:
  %x = sitofp i32 %n to double
  br i1 %c, label %l1, label %l2
l1:
  %a1 = fadd double %x, 1.000000e+00
  br label %merge
l2:
  %a2 = fsub double %x, 1.000000e+00
  br label %merge
merge:
  %p = phi double [ %a1, %l1 ], [ %a2, %l2 ]
  %c1 = fcmp olt double %p, 2.000000e+00
  br i1 %c1, label %inner, label %exit
inner:
  %c2 = fcmp ogt double %p, 1.000000e+00
  br i1 %c2, label %proj, label %else
proj:
  ret double 1.000000e+00
else:
  ret double 2.000000e+00
exit:
  ret double 3.000000e+00
}
; CHECK-LABEL: @phi_edges_provable(
; CHECK: br i1 %c1, label %inner.split, label %exit
; CHECK: inner.split:
; CHECK-NEXT: br label %else

; One unprovable edge (fdiv) makes the whole phi unprovable: refused.
define double @phi_edge_unprovable(i32 %n, double %d, i1 %c) {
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
  %c1 = fcmp olt double %p, 2.000000e+00
  br i1 %c1, label %inner, label %exit
inner:
  %c2 = fcmp ogt double %p, 1.000000e+00
  br i1 %c2, label %proj, label %exit
proj:
  ret double 1.000000e+00
exit:
  ret double 3.000000e+00
}
; CHECK-LABEL: @phi_edge_unprovable(
; CHECK: br i1 %c1, label %inner, label %exit

; Loop-header phi: the backedge value is loop-varying, never modeled.
define double @loop_header_phi_refused(i32 %n) {
entry:
  %x = sitofp i32 %n to double
  br label %head
head:
  %iv = phi double [ %x, %entry ], [ %x2, %latch ]
  %c1 = fcmp olt double %iv, 2.000000e+00
  br i1 %c1, label %body, label %exit
body:
  %c2 = fcmp ogt double %iv, 1.000000e+00
  br i1 %c2, label %proj, label %latch
proj:
  br label %latch
latch:
  %x2 = fadd double %x, 1.000000e+00
  br label %head
exit:
  ret double 0.000000e+00
}
; CHECK-LABEL: @loop_header_phi_refused(
; CHECK: br i1 %c1, label %body, label %exit

; An int32-out-of-range constant stops the chain walk; the fadd is the base.
define double @fadd_chain_const_range_refused(i32 %n) {
entry:
  %s = sitofp i32 %n to double
  %t = fadd double %s, 1.000000e+10
  %c1 = fcmp ogt double %t, 2.000000e+00
  br i1 %c1, label %inner, label %exit
inner:
  %c2 = fcmp olt double %t, 1.000000e+00
  br i1 %c2, label %proj, label %exit
proj:
  ret double 1.000000e+00
exit:
  ret double 3.000000e+00
}
; CHECK-LABEL: @fadd_chain_const_range_refused(
; CHECK: br i1 %c1, label %inner, label %exit
