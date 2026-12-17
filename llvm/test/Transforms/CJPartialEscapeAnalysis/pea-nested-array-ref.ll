; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt '-passes=cj-pea' -S < %s | FileCheck %s

; Regression test for issue #251: countArrayOffsets must use the byte size of
; the nested array element as the stride. The reference in the second inner
; array must be copied to the escaping destination object, so %ref cannot be
; stack-allocated.

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i32*, i8*, i8*, i8*, %TypeInfo*, i8*, i8* }
%ObjLayout.Ref = type { i64 }
%Nested = type { [2 x [2 x i8 addrspace(1)*]] }
%ObjLayout.Dst = type { %Nested }

@Ref.ti = internal global %TypeInfo zeroinitializer, !RelatedType !0
@Dst.ti = internal global %TypeInfo zeroinitializer, !RelatedType !1
@g = global i8 addrspace(1)* null

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)
declare void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)*, i8 addrspace(1)*, i8*, i64)

define void @foo() gc "cangjie" {
; CHECK-LABEL: @foo(
; CHECK-NOT: alloca { %TypeInfo*, %ObjLayout.Ref }
; CHECK: call {{.*}}@CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Ref.ti to i8*), i32 16)
entry:
  %ref = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Ref.ti to i8*), i32 16)
  %src = alloca %Nested, align 8
  %slot = getelementptr inbounds %Nested, %Nested* %src, i32 0, i32 0, i64 1, i64 1
  store i8 addrspace(1)* %ref, i8 addrspace(1)** %slot, align 8
  %dst = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Dst.ti to i8*), i32 40)
  %dstp = getelementptr inbounds i8, i8 addrspace(1)* %dst, i64 8
  %srcp = bitcast %Nested* %src to i8*
  call void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)* %dst, i8 addrspace(1)* %dstp, i8* %srcp, i64 32)
  store i8 addrspace(1)* %dst, i8 addrspace(1)** @g, align 8
  ret void
}

!0 = !{!"ObjLayout.Ref"}
!1 = !{!"ObjLayout.Dst"}
