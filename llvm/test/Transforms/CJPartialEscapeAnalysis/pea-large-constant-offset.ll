; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt '-passes=cj-pea' -S < %s | FileCheck %s

; Regression test for issue #251: a write at byte offset 2^32 + 16 must not
; be confused with the GC-reference field at offset 16. The value stored in
; that field is loaded and passed to an escaping call, so it must stay on the
; heap.

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i32*, i8*, i8*, i8*, %TypeInfo*, i8*, i8* }
%ObjLayout.Base = type { i64, i8 addrspace(1)* }
%ObjLayout.Keep = type { i64 }
%ObjLayout.Other = type { i64 }

@Base.ti = internal global %TypeInfo zeroinitializer, !RelatedType !0
@Keep.ti = internal global %TypeInfo zeroinitializer, !RelatedType !1
@Other.ti = internal global %TypeInfo zeroinitializer, !RelatedType !2

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)
declare void @escape(i8 addrspace(1)*)

define void @foo() gc "cangjie" {
; CHECK-LABEL: @foo(
; CHECK-NOT: alloca { %TypeInfo*, %ObjLayout.Keep }
; CHECK: call {{.*}}@CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Keep.ti to i8*), i32 16)
entry:
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Base.ti to i8*), i32 24)
  %keep = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Keep.ti to i8*), i32 16)
  %other = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Other.ti to i8*), i32 16)
  %p16 = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  %p16.r = bitcast i8 addrspace(1)* %p16 to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %keep, i8 addrspace(1)* addrspace(1)* %p16.r, align 8
  %phuge = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 4294967312
  %phuge.r = bitcast i8 addrspace(1)* %phuge to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %other, i8 addrspace(1)* addrspace(1)* %phuge.r, align 8
  %v = load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %p16.r, align 8
  call void @escape(i8 addrspace(1)* %v)
  ret void
}

!0 = !{!"ObjLayout.Base"}
!1 = !{!"ObjLayout.Keep"}
!2 = !{!"ObjLayout.Other"}
