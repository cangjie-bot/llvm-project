; RUN: opt -cj-rewrite-statepoint -S < %s | FileCheck %s
; RUN: opt -passes=cj-rewrite-statepoint -S < %s | FileCheck %s

; A selected field address remains live across the safepoint for the next loop
; iteration. The non-inbounds GEP must be traced to its heap base so that the
; selected address is relocated instead of being reused after GC.

declare void @safepoint() gc "cangjie"
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* nocapture, i8 addrspace(1)* addrspace(1)* nocapture)

define i64 @non_inbounds_gep_select(i1 %cond, i8 addrspace(1)* %o2, i8 addrspace(1)* %b1, i64 %n) gc "cangjie" {
entry:
  %slot = alloca i8 addrspace(1)*, align 8
  store i8 addrspace(1)* %b1, i8 addrspace(1)** %slot, align 8
  %o2.i8 = bitcast i8 addrspace(1)* %o2 to i8* addrspace(1)*
  %field.gep = getelementptr i8*, i8* addrspace(1)* %o2.i8, i64 2
  %field = bitcast i8* addrspace(1)* %field.gep to i8 addrspace(1)* addrspace(1)*
  %slot.as1 = addrspacecast i8 addrspace(1)** %slot to i8 addrspace(1)* addrspace(1)*
  %selected = select i1 %cond, i8 addrspace(1)* addrspace(1)* %slot.as1, i8 addrspace(1)* addrspace(1)* %field
  %selected.cast = bitcast i8 addrspace(1)* addrspace(1)* %selected to i8* addrspace(1)* addrspace(1)*
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %sum = phi i64 [ 0, %entry ], [ %add, %loop ]
  %selected.i8 = bitcast i8 addrspace(1)* addrspace(1)* %selected to i8 addrspace(1)*
  %selected.field = bitcast i8* addrspace(1)* addrspace(1)* %selected.cast to i8 addrspace(1)* addrspace(1)*
  %object = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %selected.i8, i8 addrspace(1)* addrspace(1)* %selected.field)
; CHECK-LABEL: define i64 @non_inbounds_gep_select
; CHECK: [[SELECTED:%.*]] = phi i8 addrspace(1)* addrspace(1)* [ %selected, %entry ], [ %selected.reloc.casted, %loop ]
; CHECK: [[SELECTEDCAST:%.*]] = phi i8* addrspace(1)* addrspace(1)* [ %selected.cast, %entry ], [ %selected.cast.reloc.casted, %loop ]
; CHECK: [[READBASE:%.*]] = bitcast i8 addrspace(1)* addrspace(1)* [[SELECTED]] to i8 addrspace(1)*
; CHECK: [[READFIELD:%.*]] = bitcast i8* addrspace(1)* addrspace(1)* [[SELECTEDCAST]] to i8 addrspace(1)* addrspace(1)*
; CHECK: call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* [[READBASE]], i8 addrspace(1)* addrspace(1)* [[READFIELD]])
; CHECK: %token = call token (...) @llvm.cj.gc.statepoint
; CHECK-SAME: "gc-live"(
; CHECK-SAME: i8 addrspace(1)* addrspace(1)* [[SELECTED]],
; CHECK-SAME: "struct-live"(i8 addrspace(1)** %slot)
; CHECK: %selected.reloc = call coldcc i8 addrspace(1)* @llvm.cj.gc.relocate.p1i8(token %token
  call void @safepoint()
  %object.i8 = bitcast i8 addrspace(1)* %object to i8* addrspace(1)*
  %value.gep = getelementptr i8*, i8* addrspace(1)* %object.i8, i64 1
  %value.ptr = bitcast i8* addrspace(1)* %value.gep to i64 addrspace(1)*
  %value = load i64, i64 addrspace(1)* %value.ptr, align 8
  %add = add i64 %sum, %value
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret i64 %add
}
