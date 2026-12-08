; RUN: opt -cj-simple-range-analysis -cj-simple-ra-max-prove-depth=4 -S < %s | FileCheck %s

; The proof depth cap is lowered from 2^12 to 4 to exercise the height
; bookkeeping: a memoized subgraph must still consume its height when reused
; deeper, otherwise the cap that bounds |value| is bypassed.

; %d3 is a 3-step chain memoized at depth 1 (1 + 3 = 4 = cap); the second phi
; incoming %y4 reaches it at depth 5, so the phi (height 7) is not proven and
; %u stays as written instead of "fadd double %p, 3.0".
define double @phi_height_budget_refused(i32 %n, i1 %c) {
entry:
  %s = sitofp i32 %n to double
  %d1 = fadd double %s, 1.000000e+00
  %d2 = fadd double %d1, 1.000000e+00
  %d3 = fadd double %d2, 1.000000e+00
  br i1 %c, label %l1, label %l2
l1:
  br label %merge
l2:
  %y1 = fadd double %d3, 1.000000e+00
  %y2 = fadd double %y1, 1.000000e+00
  %y3 = fadd double %y2, 1.000000e+00
  %y4 = fadd double %y3, 1.000000e+00
  br label %merge
merge:
  %p = phi double [ %d3, %l1 ], [ %y4, %l2 ]
  %t = fadd double %p, 2.000000e+00
  %u = fadd double %t, 1.000000e+00
  ret double %u
}
; CHECK-LABEL: @phi_height_budget_refused(
; CHECK: %p = phi double
; CHECK-NEXT: %t = fadd double %p, 2.000000e+00
; CHECK-NEXT: %u = fadd double %t, 1.000000e+00
; CHECK-NOT: fadd double %p, 3.000000e+00
