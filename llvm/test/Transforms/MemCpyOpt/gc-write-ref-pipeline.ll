; RUN: opt -passes='cj-gcinstr-replace,memcpyopt,cj-gcinstr-restore' -S < %s | FileCheck %s
; RUN: opt -passes='cj-gcinstr-replace,loop-idiom,cj-gcinstr-restore' -S < %s | FileCheck %s
;
; Through the real sequence: cj-gcinstr-replace turns the write barriers into
; stores, the middle-end pass must not fold them into a memset, and
; cj-gcinstr-restore must turn them back into barrier calls. See llvm-project
; issue #242.

%S = type { i8 addrspace(1)*, i8 addrspace(1)* }

declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)* nocapture, i8 addrspace(1)* addrspace(1)* nocapture)

; CHECK-LABEL: @clear_two(
; CHECK: call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* null,
; CHECK: call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* null,
; CHECK-NOT: llvm.memset
define void @clear_two(%S addrspace(1)* %s) gc "cangjie" {
entry:
  %a = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 0
  %b = getelementptr inbounds %S, %S addrspace(1)* %s, i32 0, i32 1
  %s8 = bitcast %S addrspace(1)* %s to i8 addrspace(1)*
  call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* null, i8 addrspace(1)* %s8, i8 addrspace(1)* addrspace(1)* %a)
  call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* null, i8 addrspace(1)* %s8, i8 addrspace(1)* addrspace(1)* %b)
  ret void
}

; CHECK-LABEL: @clear_arr(
; CHECK: call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* null,
; CHECK-NOT: llvm.memset
define void @clear_arr(i8 addrspace(1)* addrspace(1)* %arr, i64 %n) gc "cangjie" {
entry:
  %cmp = icmp sgt i64 %n, 0
  br i1 %cmp, label %loop, label %exit
loop:
  %i = phi i64 [ 0, %entry ], [ %inc, %loop ]
  %gep = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %arr, i64 %i
  %arr8 = bitcast i8 addrspace(1)* addrspace(1)* %arr to i8 addrspace(1)*
  call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* null, i8 addrspace(1)* %arr8, i8 addrspace(1)* addrspace(1)* %gep)
  %inc = add nsw i64 %i, 1
  %done = icmp eq i64 %inc, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}
