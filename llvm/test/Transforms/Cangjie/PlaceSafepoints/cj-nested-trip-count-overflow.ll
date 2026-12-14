; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt < %s -passes=place-safepoints --cangjie-pipeline -S | FileCheck %s

; mustBeCJFiniteCountedLoop multiplies the outer backedge count by the subloop
; count to decide whether the whole nest is a short counted loop.  The product
; has to be computed with overflow detection: a plain 64-bit multiply wraps
; around, so a nest that is effectively endless can pass for a short counted
; loop and lose its backedge poll, and the thread running it can never reach a
; safepoint while GC stops the world.
; https://gitcode.com/Cangjie/llvm-project/issues/241

; The IR below is not hand written.  It is what cjc emits for the following
; Cangjie program at -O2, captured right before place-safepoints runs
; (opt -O2 --cangjie-pipeline -S -print-before=place-safepoints):
;
;   var arr: Array<Int64> = Array<Int64>(8, repeat: 0)
;
;   func nested(): Unit {
;       var i: Int64 = 0
;       while (i < 281479271743491) {
;           var j: Int64 = 0
;           while (j < 65536) {
;               arr[(i + j) & 7] = j
;               j = j + 1
;           }
;           i = i + 1
;       }
;   }
;
;   main(): Int64 {
;       nested()
;       return arr[0]
;   }
;
; The outer loop leaves at 281479271743491 and the inner one at 65536, so the
; backedge counts are 281479271743490 and 65535.  Their product is 2^64 +
; 65534, which wraps to 65534 in a 64-bit multiply and therefore fits in the
; 32-bit counted loop width.  Before the fix the outer backedge (bb6) got no
; poll at all.
;
; The array access keeps a bounds check inside the nest, so the outer loop has
; an exit whose exact count SCEV cannot compute.  getConstantMaxBackedgeTakenCount
; still bounds the loop, because it only needs the exits that dominate the
; latch, so the first multiplication is reached here as well: it overflows, and
; the second multiplication, fed by getExitCount, is then tried with the same
; count and overflows too.  A nest whose loops have a single exit each is
; covered by cj-nested-trip-count-overflow-max-backedge.ll.
;
; Only the functions that have nothing to do with the loop nest were dropped,
; together with the debug info; the loop nest itself is untouched.

; The outer latch is the only place that compares against the outer bound, so
; anchoring on that comparison is enough to pin the poll to the outer backedge.
; CHECK-LABEL: define void @_CN7default6nestedHv(
; CHECK:       icmp eq i64 %{{[0-9]+}}, 281479271743491
; CHECK-NEXT:  call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK-NEXT:  br i1

; ModuleID = 'nested_trip_count_overflow'
source_filename = "0-default"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { i8*, i8, i8, i16, i32, %BitMap*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, %ExtensionDef**, i8*, i8* }
%BitMap = type { i32, [0 x i8] }
%ExtensionDef = type { i32, i8, i8, i16, i8*, i8*, i8*, i8* }
%"record.std.core:Array<T>" = type { i8 addrspace(1)*, i64, i64 }
%Unit.Type = type {}
%"record.std.core:String" = type { i8 addrspace(1)*, i32, i32 }
%ArrayLayout.Int64 = type { %ArrayBase, [0 x i64] }
%ArrayBase = type { i64 }

@_CN7default3arrE = global %"record.std.core:Array<T>" zeroinitializer, align 8, !GlobalVarType !2, !ReflectionGV !3 #1
@"std.core:IndexOutOfBoundsException.ti" = external global %TypeInfo, !RelatedType !7 #2

define private i32 @"__cj_personality_v0$"(...) {
entry:
  ret i32 0
}

; Function Attrs: noinline
define void @_CN7default6nestedHv(%Unit.Type* noalias nocapture readnone sret(%Unit.Type) %0) local_unnamed_addr #15 gc "cangjie" personality i32 (...)* @"__cj_personality_v0$" {
allocas:
  call cangjiegccc void @CJ_MCC_StackCheck()
  %1 = alloca %"record.std.core:String", align 8
  %2 = tail call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** getelementptr inbounds (%"record.std.core:Array<T>", %"record.std.core:Array<T>"* @_CN7default3arrE, i64 0, i32 0))
  %.sroa.3.8.copyload = load i64, i64* getelementptr inbounds (%"record.std.core:Array<T>", %"record.std.core:Array<T>"* @_CN7default3arrE, i64 0, i32 1), align 8
  %.sroa.5.8.copyload = load i64, i64* getelementptr inbounds (%"record.std.core:Array<T>", %"record.std.core:Array<T>"* @_CN7default3arrE, i64 0, i32 2), align 8
  %ti.payload = getelementptr i8, i8 addrspace(1)* %2, i64 8
  %3 = bitcast i8 addrspace(1)* %ti.payload to %ArrayLayout.Int64 addrspace(1)*
  br label %bb5.preheader

bb5.preheader:                                    ; preds = %bb6, %allocas
  %i.012 = phi i64 [ 0, %allocas ], [ %11, %bb6 ]
  %4 = and i64 %i.012, 7
  %5 = tail call i64 @llvm.usub.sat.i64(i64 %.sroa.5.8.copyload, i64 %4)
  %umin19 = tail call i64 @llvm.umin.i64(i64 %5, i64 65535)
  %6 = add nuw nsw i64 %umin19, 1
  %min.iters.check = icmp ult i64 %umin19, 8
  br label %bb7

bb7:                                              ; preds = %bb10, %bb5.preheader
  %j.011 = phi i64 [ %10, %bb10 ], [ 0, %bb5.preheader ]
  %7 = add nuw nsw i64 %i.012, %j.011
  %and = and i64 %7, 7
  %icmpuge.not = icmp ult i64 %and, %.sroa.5.8.copyload
  br i1 %icmpuge.not, label %bb10, label %bb11

bb11:                                             ; preds = %bb7
  %8 = bitcast %"record.std.core:String"* %1 to i8*
  call void @llvm.memset.p0i8.i64(i8* nonnull align 8 %8, i8 0, i64 16, i1 false)
  call void @"_CNatUarray$37arrayIndexOutOfBoundsExceptionMessageHll"(%"record.std.core:String"* noalias nonnull sret(%"record.std.core:String") %1, i64 %.sroa.5.8.copyload, i64 %and)
  call void @"__cj$exception_tail_helper_string"(%TypeInfo* @"std.core:IndexOutOfBoundsException.ti", void (i8 addrspace(1)*, %"record.std.core:String"*, %TypeInfo*)* @"_CNat25IndexOutOfBoundsException6<init>HRNat6StringE", %"record.std.core:String"* %1) #33
  unreachable

bb10:                                             ; preds = %bb7
  %9 = add i64 %.sroa.3.8.copyload, %and
  %arr.idx.get.gep = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %3, i64 0, i32 1, i64 %9
  store i64 %j.011, i64 addrspace(1)* %arr.idx.get.gep, align 8
  %10 = add nuw nsw i64 %j.011, 1
  %exitcond.not = icmp eq i64 %10, 65536
  br i1 %exitcond.not, label %bb6, label %bb7, !llvm.loop !20

bb6:                                              ; preds = %bb10
  %11 = add nuw nsw i64 %i.012, 1
  %exitcond13.not = icmp eq i64 %11, 281479271743491
  br i1 %exitcond13.not, label %bb3, label %bb5.preheader

bb3:                                              ; preds = %bb6
  ret void
}

declare void @"_CNatUarray$37arrayIndexOutOfBoundsExceptionMessageHll"(%"record.std.core:String"* noalias sret(%"record.std.core:String"), i64, i64) local_unnamed_addr gc "cangjie"

declare void @"_CNat25IndexOutOfBoundsException6<init>HRNat6StringE"(i8 addrspace(1)*, %"record.std.core:String"* nocapture readonly, %TypeInfo*) local_unnamed_addr gc "cangjie"

declare noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32) #22

declare void @CJ_MCC_ThrowException(i8 addrspace(1)*) #21

declare i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** nocapture) #25

declare i64 @llvm.umin.i64(i64, i64) #27

declare i64 @llvm.usub.sat.i64(i64, i64) #27

; Function Attrs: cold minsize noinline noreturn optsize
define internal void @"__cj$exception_tail_helper_string"(%TypeInfo* %ti, void (i8 addrspace(1)*, %"record.std.core:String"*, %TypeInfo*)* %ctor, %"record.std.core:String"* %msg) #29 gc "cangjie" personality i32 (...)* @"__cj_personality_v0$" {
entry:
  call cangjiegccc void @CJ_MCC_StackCheck()
  %0 = getelementptr inbounds %TypeInfo, %TypeInfo* %ti, i32 0, i32 4
  %1 = load i32, i32* %0, align 4
  %2 = add i32 %1, 15
  %3 = and i32 %2, -8
  %4 = bitcast %TypeInfo* %ti to i8*
  %5 = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* %4, i32 %3)
  call void %ctor(i8 addrspace(1)* %5, %"record.std.core:String"* %msg, %TypeInfo* %ti)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %5)
  unreachable
}

declare void @CJ_MCC_StackCheck() local_unnamed_addr #30

declare void @llvm.memset.p0i8.i64(i8* nocapture writeonly, i8, i64, i1 immarg) #31

attributes #1 = { "CJGlobalValue" }
attributes #2 = { "CFileKlass" }
attributes #15 = { "EscapeAnalysis" }
attributes #21 = { "cj-runtime" "gc-leaf-function" }
attributes #22 = { argmemonly "cj-heapmalloc" "cj-runtime" }
attributes #25 = { argmemonly nounwind readonly }
attributes #27 = { nocallback nofree nosync nounwind readnone speculatable willreturn }
attributes #29 = { cold minsize noinline noreturn optsize }
attributes #30 = { "cj-stack-check" }
attributes #31 = { argmemonly nocallback nofree nounwind willreturn writeonly }
attributes #33 = { noreturn }

!llvm.module.flags = !{!12, !13, !14, !15}
!functions = !{}
!global_variables = !{!3}

!2 = !{!"RNat5ArrayIG_El"}
!3 = !{!"arr", !"std.core:Array<Int64>.ti", !"_CN7default3arrE", !4}
!4 = !{!"reflectVersion1", !"none"}
!7 = !{!"ObjLayout.std.core:IndexOutOfBoundsException"}
!12 = !{i32 2, !"CJBC", i32 1}
!13 = !{i32 2, !"Cangjie_OPT", i32 1}
!14 = !{i32 2, !"Debug Info Version", i32 3}
!15 = !{i32 2, !"Dwarf Version", i32 4}
!18 = distinct !{!18, !19}
!19 = !{!"llvm.loop.isvectorized", i32 1}
!20 = distinct !{!20, !19}
