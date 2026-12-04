; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -cj-rewrite-statepoint -cj-rewrite-statepoint-test-opt-level=2 -S < %s | FileCheck %s
; RUN: opt -passes=cj-rewrite-statepoint -cj-rewrite-statepoint-test-opt-level=2 -S < %s | FileCheck %s

; Pointer array elements use the target ABI pointer size as their stride. On
; arm32 the two reference slots are at offsets 0 and 4, not 0 and 8.

target datalayout = "e-m:e-p:32:32-Fi8-i64:64-v64:64-v128:64-a:0:32-n32-S64"
target triple = "armv7-unknown-linux-gnueabihf"

%rec = type { [2 x i8 addrspace(1)*] }

declare void @stack_check()
declare void @sink(%rec addrspace(1)*)
declare void @llvm.memset.p0i8.i64(i8* writeonly, i8, i64, i1 immarg)

; CHECK-LABEL: define void @drop_pointer_array_slots_arm32
; CHECK:         [[OBJ:%.*]] = alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         store i8 addrspace(1)* null, i8 addrspace(1)** %slot0, align 4
; CHECK:         store i8 addrspace(1)* null, i8 addrspace(1)** %slot1, align 4

define void @drop_pointer_array_slots_arm32(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 4
  %slot0 = getelementptr inbounds %rec, %rec* %obj, i32 0, i32 0, i32 0
  store i8 addrspace(1)* null, i8 addrspace(1)** %slot0, align 4
  %slot1 = getelementptr inbounds %rec, %rec* %obj, i32 0, i32 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %slot1, align 4
  %phi = select i1 %cond, %rec* %obj, %rec* %obj
  %cast = addrspacecast %rec* %phi to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %cast)
  ret void
}

; CHECK-LABEL: define void @keep_pointer_array_missing_slot_arm32
; CHECK:         [[OBJ:%.*]] = alloca %rec
; CHECK:         call void @llvm.memset.p0i8.i64(i8* align 8 {{.*}}, i8 0, i64 8, i1 false)
; CHECK:         store i8 addrspace(1)* null, i8 addrspace(1)** %slot0, align 4

define void @keep_pointer_array_missing_slot_arm32(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 4
  %slot0 = getelementptr inbounds %rec, %rec* %obj, i32 0, i32 0, i32 0
  store i8 addrspace(1)* null, i8 addrspace(1)** %slot0, align 4
  %phi = select i1 %cond, %rec* %obj, %rec* %obj
  %cast = addrspacecast %rec* %phi to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %cast)
  ret void
}
