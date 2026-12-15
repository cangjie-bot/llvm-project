; RUN: opt -passes=loop-idiom -S < %s | FileCheck %s
;
; Same as the MemCpyOpt case, for the loop idiom: clearing an array of
; references element by element must keep the per-element write barriers, so
; the stores may not become a memset. cj-gcinstr-restore rebuilds the barrier
; from the operand types and never reads the !GC_Write_Ref_IID metadata, so a
; store that lost it on the way is still a barrier. See llvm-project issue
; #242.

; CHECK-LABEL: @clear_arr(
; CHECK: store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %gep, align 8, !GC_Write_Ref_IID
; CHECK-NOT: llvm.memset
define void @clear_arr(i8 addrspace(1)* addrspace(1)* %arr, i64 %n) gc "cangjie" {
entry:
  %cmp = icmp sgt i64 %n, 0
  br i1 %cmp, label %loop, label %exit
loop:
  %i = phi i64 [ 0, %entry ], [ %inc, %loop ]
  %gep = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %arr, i64 %i
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %gep, align 8, !GC_Write_Ref_IID !0
  %inc = add nsw i64 %i, 1
  %done = icmp eq i64 %inc, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; The metadata was dropped by an earlier transform, but restore still rebuilds
; the barrier from the operand types.
; CHECK-LABEL: @clear_arr_metadata_less(
; CHECK: store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %gep, align 8
; CHECK-NOT: llvm.memset
define void @clear_arr_metadata_less(i8 addrspace(1)* addrspace(1)* %arr, i64 %n) gc "cangjie" {
entry:
  %cmp = icmp sgt i64 %n, 0
  br i1 %cmp, label %loop, label %exit
loop:
  %i = phi i64 [ 0, %entry ], [ %inc, %loop ]
  %gep = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %arr, i64 %i
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %gep, align 8
  %inc = add nsw i64 %i, 1
  %done = icmp eq i64 %inc, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; Outside a gc "cangjie" function the same loop must still become a memset.
; CHECK-LABEL: @clear_arr_plain(
; CHECK: call void @llvm.memset
define void @clear_arr_plain(i8 addrspace(1)* addrspace(1)* %arr, i64 %n) {
entry:
  %cmp = icmp sgt i64 %n, 0
  br i1 %cmp, label %loop, label %exit
loop:
  %i = phi i64 [ 0, %entry ], [ %inc, %loop ]
  %gep = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %arr, i64 %i
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %gep, align 8
  %inc = add nsw i64 %i, 1
  %done = icmp eq i64 %inc, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

!0 = !{}
