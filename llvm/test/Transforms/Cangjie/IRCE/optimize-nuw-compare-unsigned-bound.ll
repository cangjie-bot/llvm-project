; RUN: opt < %s -passes='function(irce)' --cangjie-pipeline -S | FileCheck %s

; "c - b" in the optimizeNUWCompare rewrite may only be selected when b does
; not exceed c in the unsigned sense: for a b that is unsigned-greater than c
; (a negative b, say) "a + b" can only be below c by wrapping, which is what the
; nuw flag on the add rules out, so such a check always fails.  A signed
; comparison selects "c - b" there and turns the failing check into a passing
; one, i.e. it deletes the bounds check exactly when it is needed.

define void @unsigned_bound(i64* %arr, i64 %len, i64 %n, i64 %k) {
entry:
  %first.itr.check = icmp sgt i64 %n, 0
  br i1 %first.itr.check, label %loop, label %exit

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %inbounds ]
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

; CHECK-LABEL: @unsigned_bound(
; CHECK:       loop.preheader:
; CHECK:         [[CMP:%.*]] = icmp ule i64 %k, %len
; CHECK-NEXT:    [[SUB:%.*]] = sub i64 %len, %k
; CHECK-NEXT:    [[SEL:%.*]] = select i1 [[CMP]], i64 [[SUB]], i64 0
; CHECK:       loop:
; CHECK:         [[BOUND:%.*]] = icmp ult i64 %i, [[SEL]]
; CHECK-NEXT:    br i1 [[BOUND]], label %inbounds, label %oob

declare void @throw_oob()

!0 = !{!"branch_weights", i32 1000, i32 1}
