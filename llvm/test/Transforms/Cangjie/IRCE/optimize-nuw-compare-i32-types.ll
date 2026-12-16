; RUN: opt < %s -passes='function(irce)' --cangjie-pipeline -S | FileCheck %s

; The zero of the inserted select must take the width of the compared
; operands.  With a hardcoded i64 zero a 32 bit index produced a select with
; mismatched operand types, which aborts the compiler in an assertions build.

define void @i32_index(i32* %arr, i32 %len, i32 %n, i32 %k) {
entry:
  %first.itr.check = icmp sgt i32 %n, 0
  br i1 %first.itr.check, label %loop, label %exit

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %inbounds ]
  %idx = add nuw i32 %i, %k
  %chk = icmp ult i32 %idx, %len
  br i1 %chk, label %inbounds, label %oob, !prof !0

inbounds:
  %p = getelementptr inbounds i32, i32* %arr, i32 %idx
  store i32 %i, i32* %p
  %i.next = add nuw nsw i32 %i, 1
  %next = icmp slt i32 %i.next, %n
  br i1 %next, label %loop, label %exit, !prof !0

oob:
  call void @throw_oob()
  unreachable

exit:
  ret void
}

; CHECK-LABEL: @i32_index(
; CHECK:       loop.preheader:
; CHECK:         [[CMP:%.*]] = icmp ule i32 %k, %len
; CHECK-NEXT:    [[SUB:%.*]] = sub i32 %len, %k
; CHECK-NEXT:    [[SEL:%.*]] = select i1 [[CMP]], i32 [[SUB]], i32 0
; CHECK:       loop:
; CHECK:         [[BOUND:%.*]] = icmp ult i32 %i, [[SEL]]
; CHECK-NEXT:    br i1 [[BOUND]], label %inbounds, label %oob

declare void @throw_oob()

!0 = !{!"branch_weights", i32 1000, i32 1}
