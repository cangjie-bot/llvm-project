; RUN: opt < %s '-passes=cj-pea' -cj-disable-partial-ea -S | FileCheck %s

%TypeInfo = type { i8 }
%ObjLayout.Box = type { %TypeInfo*, %ObjLayout.Payload }
%ObjLayout.Payload = type { %TypeInfo*, i8 addrspace(1)* }

@Box.ti = global %TypeInfo zeroinitializer, !RelatedType !0
@Payload.ti = global %TypeInfo zeroinitializer, !RelatedType !1

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)

; %box models a PEA-stackified object from an earlier round.  A later round
; stores a fresh object into its reference field: that payload must stay on
; the heap because the field-depth escape path of %box was lost with !ea_val.
define void @test() gc "cangjie" {
; CHECK-LABEL: define void @test(
; CHECK: %box = alloca {{.*}}!ea_val
; CHECK-NOT: %payload = alloca
; CHECK: %payload = call {{.*}}@CJ_MCC_NewObject
entry:
  %box = alloca %ObjLayout.Box, align 8, !ea_val !2
  %payload = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Payload.ti to i8*), i32 24)
  %payload.field = getelementptr inbounds %ObjLayout.Box, %ObjLayout.Box* %box, i64 0, i32 1, i32 1
  %payload.as1 = addrspacecast i8 addrspace(1)** %payload.field to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %payload, i8 addrspace(1)* addrspace(1)* %payload.as1, align 8
  ret void
}

!0 = !{!"ObjLayout.Box"}
!1 = !{!"ObjLayout.Payload"}
!2 = !{}
