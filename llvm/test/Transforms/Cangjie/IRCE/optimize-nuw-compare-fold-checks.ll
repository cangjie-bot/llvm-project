; RUN: opt < %s -passes='function(irce)' --cangjie-pipeline -S | FileCheck %s

; The range checks recognized by IRCE may only be folded away once
; LoopConstrainer really split the loop.  LoopConstrainer::run() can give up
; before touching the loop (the Cangjie pipeline does that whenever both a
; pre-loop and a post-loop are needed), and then the checks are still live:
; folding them deletes the array bounds check.
;
; For "i + k <u len" with a negatable k the safe iteration range needs both a
; pre-loop and a post-loop, so the loop stays as is and the check must survive.

define void @keep_check_when_loop_not_constrained(i64* %arr, i64 %len, i64 %s, i64 %n, i64 %k) {
entry:
  %start = and i64 %s, 255
  %first.itr.check = icmp slt i64 %start, %n
  br i1 %first.itr.check, label %loop, label %exit

loop:
  %i = phi i64 [ %start, %entry ], [ %i.next, %inbounds ]
  %idx = add nuw i64 %i, %k
  %chk = icmp ult i64 %idx, %len
  br i1 %chk, label %inbounds, label %oob, !prof !0

inbounds:
  %p = getelementptr inbounds i64, i64* %arr, i64 %idx
  store i64 %i, i64* %p
  %i.next = add nuw nsw i64 %i, 1
  %next = icmp slt i64 %i.next, %n
  br i1 %next, label %loop, label %exit, !prof !0

oob:
  call void @throw_oob()
  unreachable

exit:
  ret void
}

; The split artefacts are created after the latch, so they are printed below
; "loop:", not above it: the CHECK-NOTs have to trail the positive checks of
; this function to cover them at all.
; CHECK-LABEL: @keep_check_when_loop_not_constrained(
; CHECK:       loop:
; CHECK:         [[IDX:%.*]] = add nuw i64 %i, %k
; CHECK-NEXT:    [[BOUND:%.*]] = icmp ult i64 %i, {{.*}}
; CHECK-NEXT:    br i1 [[BOUND]], label %inbounds, label %oob
; CHECK-NOT:     main.pseudo.exit
; CHECK-NOT:     loop.postloop

; With a non-negative constant offset only a post-loop is needed, so the loop is
; constrained and the range check may be folded to "always in bounds".  This is
; the behaviour the fix above must not disable.

define void @fold_check_when_loop_constrained(i64* %arr, i64 %len, i64 %n) {
entry:
  %first.itr.check = icmp sgt i64 %n, 0
  br i1 %first.itr.check, label %loop, label %exit

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %inbounds ]
  %idx = add nuw i64 %i, 8
  %chk = icmp ult i64 %idx, %len
  br i1 %chk, label %inbounds, label %oob, !prof !0

inbounds:
  %p = getelementptr inbounds i64, i64* %arr, i64 %idx
  store i64 %i, i64* %p
  %i.next = add nuw nsw i64 %i, 1
  %next = icmp slt i64 %i.next, %n
  br i1 %next, label %loop, label %exit, !prof !0

oob:
  call void @throw_oob()
  unreachable

exit:
  ret void
}

; CHECK-LABEL: @fold_check_when_loop_constrained(
; CHECK:       loop:
; CHECK:         br i1 true, label %inbounds, label %{{.*}}
; CHECK:       main.pseudo.exit:

declare void @throw_oob()

!0 = !{!"branch_weights", i32 1000, i32 1}
