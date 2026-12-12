; RUN: opt '-passes=cj-devirtual-opt' --cangjie-pipeline -S < %s | FileCheck %s

%TypeTemplate = type { i8*, i8, i8, i16, i16, i8*, i8*, i8*, i8*, %ExtensionDef**, i16 }
%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, %ExtensionDef**, i8*, i8* }
%ExtensionDef = type { i32, i8, i8, i16, i8*, i8*, i8*, i8* }

@Int64.ti = external global %TypeInfo
@String.ti = external global %TypeInfo

@"default:Box.tt" = internal global %TypeTemplate { i8* null, i8 -128, i8 0, i16 0, i16 1, i8* null, i8* null, i8* null, i8* null, %ExtensionDef** null, i16 0 }
@"default:Pair.tt" = internal global %TypeTemplate { i8* null, i8 -128, i8 0, i16 0, i16 1, i8* null, i8* null, i8* null, i8* null, %ExtensionDef** null, i16 0 }
@"default:I.tt" = internal global %TypeTemplate { i8* null, i8 -127, i8 0, i16 0, i16 1, i8* null, i8* null, i8* null, i8* null, %ExtensionDef** null, i16 0 }

@"default:Box<Int64>.ti" = internal global %TypeInfo { i8* null, i8 -128, i8 0, i16 1, i32 16, i8* null, i32 0, i8 8, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:Box.tt" to i8*), i8* bitcast ([1 x %TypeInfo*]* @"default:Box<Int64>.ti.typeArgs" to i8*), i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:Box<Int64>.ti.typeArgs" = private unnamed_addr constant [1 x %TypeInfo*] [%TypeInfo* @Int64.ti]

@"default:Pair<Int64>.ti" = internal global %TypeInfo { i8* null, i8 -128, i8 0, i16 1, i32 16, i8* null, i32 0, i8 8, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:Pair.tt" to i8*), i8* bitcast ([1 x %TypeInfo*]* @"default:Pair<Int64>.ti.typeArgs" to i8*), i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:Pair<Int64>.ti.typeArgs" = private unnamed_addr constant [1 x %TypeInfo*] [%TypeInfo* @Int64.ti]

@"default:I<Int64>.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 8, i8* null, i32 0, i8 8, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:I.tt" to i8*), i8* bitcast ([1 x %TypeInfo*]* @"default:I<Int64>.ti.typeArgs" to i8*), i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:I<Int64>.ti.typeArgs" = private unnamed_addr constant [1 x %TypeInfo*] [%TypeInfo* @Int64.ti]

@"default:I<String>.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 8, i8* null, i32 0, i8 8, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:I.tt" to i8*), i8* bitcast ([1 x %TypeInfo*]* @"default:I<String>.ti.typeArgs" to i8*), i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:I<String>.ti.typeArgs" = private unnamed_addr constant [1 x %TypeInfo*] [%TypeInfo* @String.ti]

@"default:Box<T>_ed_default:I<T>" = internal global %ExtensionDef { i32 1, i8 1, i8 0, i16 1, i8* bitcast (%TypeTemplate* @"default:Box.tt" to i8*), i8* bitcast (%TypeTemplate* @"default:I.tt" to i8*), i8* null, i8* bitcast ([1 x i8*]* @"default:Box<T>_ed_default:I<T>.ft" to i8*) }
@"default:Box<T>_ed_default:I<T>.ft" = internal global [1 x i8*] [i8* bitcast (i64 (i8 addrspace(1)*, %TypeInfo*)* @impl to i8*)]

@"default:Pair<T>_ed_default:J" = internal global %ExtensionDef { i32 1, i8 1, i8 0, i16 1, i8* bitcast (%TypeTemplate* @"default:Pair.tt" to i8*), i8* bitcast (%TypeInfo* @"default:J.ti" to i8*), i8* null, i8* bitcast ([1 x i8*]* @"default:Pair<T>_ed_default:J.ft" to i8*) }
@"default:Pair<T>_ed_default:J.ft" = internal global [1 x i8*] [i8* bitcast (i64 (i8 addrspace(1)*, %TypeInfo*)* @impl to i8*)]

@"default:C.ti" = internal global %TypeInfo { i8* null, i8 -128, i8 0, i16 0, i32 8, i8* null, i32 0, i8 8, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:J.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 8, i8* null, i32 0, i8 8, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:C_ed_default:J" = internal global %ExtensionDef { i32 0, i8 1, i8 0, i16 1, i8* bitcast (%TypeInfo* @"default:C.ti" to i8*), i8* bitcast (%TypeInfo* @"default:J.ti" to i8*), i8* null, i8* bitcast ([1 x i8*]* @"default:C_ed_default:J.ft" to i8*) }
@"default:C_ed_default:J.ft" = internal global [1 x i8*] [i8* bitcast (i64 (i8 addrspace(1)*, %TypeInfo*)* @impl to i8*)]

define internal i64 @impl(i8 addrspace(1)* %this, %TypeInfo* %outerTI) {
  ret i64 0
}

; CHECK-LABEL: define i1 @test_generic_mismatch(
; CHECK: call i1 @CJ_MCC_IsSubType
define i1 @test_generic_mismatch() {
  %r = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:Box<Int64>.ti" to i8*), i8* bitcast (%TypeInfo* @"default:I<String>.ti" to i8*))
  ret i1 %r
}

; CHECK-LABEL: define i1 @test_generic_match(
; CHECK-NOT: CJ_MCC_IsSubType
; CHECK: ret i1 true
define i1 @test_generic_match() {
  %r = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:Box<Int64>.ti" to i8*), i8* bitcast (%TypeInfo* @"default:I<Int64>.ti" to i8*))
  ret i1 %r
}

; CHECK-LABEL: define i1 @test_generic_source_plain_itf(
; CHECK-NOT: CJ_MCC_IsSubType
; CHECK: ret i1 true
define i1 @test_generic_source_plain_itf() {
  %r = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:Pair<Int64>.ti" to i8*), i8* bitcast (%TypeInfo* @"default:J.ti" to i8*))
  ret i1 %r
}

; CHECK-LABEL: define i1 @test_non_generic(
; CHECK-NOT: CJ_MCC_IsSubType
; CHECK: ret i1 true
define i1 @test_non_generic() {
  %r = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:C.ti" to i8*), i8* bitcast (%TypeInfo* @"default:J.ti" to i8*))
  ret i1 %r
}

declare i1 @CJ_MCC_IsSubType(i8*, i8*)

attributes #0 = { "CFileKlass" }
