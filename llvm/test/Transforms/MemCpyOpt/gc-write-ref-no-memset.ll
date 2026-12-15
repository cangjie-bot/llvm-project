; RUN: opt -passes=memcpyopt -S < %s | FileCheck %s
;
; cj-gcinstr-restore rebuilds the Cangjie write barrier from a store: it turns
; addrspace(1) pointer stores back into cj_gcwrite_ref calls, which record the
; *old* value for the SATB invariant. Merging such stores into a memset loses
; the barrier. cj-gcinstr-replace marks the stores it creates with
; !GC_Write_Ref_IID, but restore never reads that metadata, so a store that
; lost it on the way is still a barrier. See llvm-project issue #242.

%S = type { i8 addrspace(1)*, i8 addrspace(1)* }

declare void @llvm.memset.p1i8.i64(i8 addrspace(1)* nocapture writeonly, i8, i64, i1 immarg)

; CHECK-LABEL: @clear_two(
; CHECK: store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %a, align 8, !GC_Write_Ref_IID
; CHECK: store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %b, align 8, !GC_Write_Ref_IID
; CHECK-NOT: llvm.memset
define void @clear_two(%S addrspace(1)* %s) gc "cangjie" {
entry:
  %a = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 0
  %b = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %a, align 8, !GC_Write_Ref_IID !0
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %b, align 8, !GC_Write_Ref_IID !0
  ret void
}

; The merge starts at the plain store and scans forward, so the barrier store
; that follows must not be swallowed by it.
; CHECK-LABEL: @clear_plain_then_barrier(
; CHECK: store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %a, align 8
; CHECK: store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %b, align 8, !GC_Write_Ref_IID
; CHECK-NOT: llvm.memset
define void @clear_plain_then_barrier(%S addrspace(1)* %s) gc "cangjie" {
entry:
  %a = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 0
  %b = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %a, align 8
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %b, align 8, !GC_Write_Ref_IID !0
  ret void
}

; Same when the merge starts at a memset.
; CHECK-LABEL: @clear_memset_then_barrier(
; CHECK: call void @llvm.memset.p1i8.i64(i8 addrspace(1)* %ai8, i8 0, i64 8, i1 false)
; CHECK: store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %b, align 8, !GC_Write_Ref_IID
; CHECK-NOT: i64 16
define void @clear_memset_then_barrier(%S addrspace(1)* %s) gc "cangjie" {
entry:
  %a = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 0
  %b = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 1
  %ai8 = bitcast i8 addrspace(1)* addrspace(1)* %a to i8 addrspace(1)*
  call void @llvm.memset.p1i8.i64(i8 addrspace(1)* %ai8, i8 0, i64 8, i1 false)
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %b, align 8, !GC_Write_Ref_IID !0
  ret void
}

; The metadata was dropped by an earlier transform, but restore still rebuilds
; the barrier from the operand types.
; CHECK-LABEL: @clear_two_metadata_less(
; CHECK: store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %a, align 8
; CHECK: store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %b, align 8
; CHECK-NOT: llvm.memset
define void @clear_two_metadata_less(%S addrspace(1)* %s) gc "cangjie" {
entry:
  %a = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 0
  %b = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %a, align 8
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %b, align 8
  ret void
}

; Outside a gc "cangjie" function the same stores must still be merged,
; otherwise the pass would lose a plain optimization.
; CHECK-LABEL: @clear_two_plain(
; CHECK: call void @llvm.memset
define void @clear_two_plain(%S addrspace(1)* %s) {
entry:
  %a = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 0
  %b = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %a, align 8
  store i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %b, align 8
  ret void
}

!0 = !{}
