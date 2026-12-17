; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt '-passes=cj-pea' -S < %s | FileCheck %s

; Regression test for issue #251: copying a struct that contains a
; zero-size flexible array member must not divide by zero when inferring
; the number of elements from the copy size.

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i32*, i8*, i8*, i8*, %TypeInfo*, i8*, i8* }
%Zero = type { i8 addrspace(1)*, [0 x {}] }
%ObjLayout.Dst = type { %Zero }

@Dst.ti = internal global %TypeInfo zeroinitializer, !RelatedType !0

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)
declare void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)*, i8 addrspace(1)*, i8*, i64)

define void @foo() gc "cangjie" {
; CHECK-LABEL: @foo(
; CHECK: ret void
entry:
  %src = alloca %Zero, align 8
  %dst = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Dst.ti to i8*), i32 16)
  %dstp = getelementptr inbounds i8, i8 addrspace(1)* %dst, i64 8
  %srcp = bitcast %Zero* %src to i8*
  call void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)* %dst, i8 addrspace(1)* %dstp, i8* %srcp, i64 8)
  ret void
}

!0 = !{!"ObjLayout.Dst"}
