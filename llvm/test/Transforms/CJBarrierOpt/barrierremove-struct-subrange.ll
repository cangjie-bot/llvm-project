; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -passes=cj-barrier-opt -S < %s | FileCheck %s

; A fixed-length copy may only lose its write barrier when the copied byte
; range really holds no GC reference. References nested in a non-first element
; of an embedded array, in an aggregate field that starts before the range, or
; in an array of arrays used to be missed.
; https://gitcode.com/Cangjie/llvm-project/issues/230

%E = type { i64, i8 addrspace(1)* }
%Outer = type { i64, [2 x %E] }
%OuterArrOfArr = type { i64, [2 x [2 x i8 addrspace(1)*]] }
%OuterRefs = type { i64, [2 x i8 addrspace(1)*] }
%RefFree = type { i64, i64 }
%OuterRefFree = type { i64, [2 x %RefFree] }
%OuterFour = type { [4 x %E] }

declare void @llvm.cj.gcwrite.struct(i8 addrspace(1)*, i8 addrspace(1)*, i8*, i64)

; outer.arr[1] covers bytes 24..40 and holds a reference at 32.
; CHECK-LABEL: define void @keep_barrier_non_first_element(
; CHECK: call void @llvm.cj.gcwrite.struct
; CHECK-NOT: call void @llvm.memcpy
define void @keep_barrier_non_first_element(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, %Outer* %value) gc "cangjie" {
entry:
  %src = getelementptr inbounds %Outer, %Outer* %value, i64 0, i32 1, i64 1
  %src8 = bitcast %E* %src to i8*
  call void @llvm.cj.gcwrite.struct(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i8* %src8, i64 16)
  ret void
}

; outer.arr[0] covers bytes 8..24 and holds a reference at 16.
; CHECK-LABEL: define void @keep_barrier_first_element(
; CHECK: call void @llvm.cj.gcwrite.struct
; CHECK-NOT: call void @llvm.memcpy
define void @keep_barrier_first_element(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, %Outer* %value) gc "cangjie" {
entry:
  %src = getelementptr inbounds %Outer, %Outer* %value, i64 0, i32 1, i64 0
  %src8 = bitcast %E* %src to i8*
  call void @llvm.cj.gcwrite.struct(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i8* %src8, i64 16)
  ret void
}

; The whole struct is copied and the references live in an array of arrays.
; CHECK-LABEL: define void @keep_barrier_array_of_array_full(
; CHECK: call void @llvm.cj.gcwrite.struct
; CHECK-NOT: call void @llvm.memcpy
define void @keep_barrier_array_of_array_full(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, %OuterArrOfArr* %value) gc "cangjie" {
entry:
  %src8 = bitcast %OuterArrOfArr* %value to i8*
  call void @llvm.cj.gcwrite.struct(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i8* %src8, i64 40)
  ret void
}

; outer.arr[1] of the array of arrays covers bytes 24..40.
; CHECK-LABEL: define void @keep_barrier_array_of_array_subrange(
; CHECK: call void @llvm.cj.gcwrite.struct
; CHECK-NOT: call void @llvm.memcpy
define void @keep_barrier_array_of_array_subrange(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, %OuterArrOfArr* %value) gc "cangjie" {
entry:
  %src = getelementptr inbounds %OuterArrOfArr, %OuterArrOfArr* %value, i64 0, i32 1, i64 1
  %src8 = bitcast [2 x i8 addrspace(1)*]* %src to i8*
  call void @llvm.cj.gcwrite.struct(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i8* %src8, i64 16)
  ret void
}

; An array of references: bytes 16..24 hold the reference of arr[1].
; CHECK-LABEL: define void @keep_barrier_ref_array_subrange(
; CHECK: call void @llvm.cj.gcwrite.struct
; CHECK-NOT: call void @llvm.memcpy
define void @keep_barrier_ref_array_subrange(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, %OuterRefs* %value) gc "cangjie" {
entry:
  %src = getelementptr inbounds %OuterRefs, %OuterRefs* %value, i64 0, i32 1, i64 1
  %src8 = bitcast i8 addrspace(1)** %src to i8*
  call void @llvm.cj.gcwrite.struct(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i8* %src8, i64 8)
  ret void
}

; No reference at all in the copied element: the barrier may go away.
; CHECK-LABEL: define void @drop_barrier_ref_free_element(
; CHECK-NOT: call void @llvm.cj.gcwrite.struct
; CHECK: call void @llvm.memcpy
define void @drop_barrier_ref_free_element(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, %OuterRefFree* %value) gc "cangjie" {
entry:
  %src = getelementptr inbounds %OuterRefFree, %OuterRefFree* %value, i64 0, i32 1, i64 1
  %src8 = bitcast %RefFree* %src to i8*
  call void @llvm.cj.gcwrite.struct(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i8* %src8, i64 16)
  ret void
}

; Only the Int64 of arr[1] (bytes 16..24) is copied, the reference at 24 is
; outside the range: the barrier may go away.
; CHECK-LABEL: define void @drop_barrier_non_ref_part_of_element(
; CHECK-NOT: call void @llvm.cj.gcwrite.struct
; CHECK: call void @llvm.memcpy
define void @drop_barrier_non_ref_part_of_element(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, %OuterFour* %value) gc "cangjie" {
entry:
  %src = getelementptr inbounds %OuterFour, %OuterFour* %value, i64 0, i32 0, i64 1
  %src8 = bitcast %E* %src to i8*
  call void @llvm.cj.gcwrite.struct(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i8* %src8, i64 8)
  ret void
}
