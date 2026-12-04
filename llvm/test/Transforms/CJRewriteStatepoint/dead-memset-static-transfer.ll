; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -cj-rewrite-statepoint -cj-rewrite-statepoint-test-opt-level=2 -S < %s | FileCheck %s
; RUN: opt -passes=cj-rewrite-statepoint -cj-rewrite-statepoint-test-opt-level=2 -S < %s | FileCheck %s
;
; A whole-object zero fill inserted for GC safety can be dropped once every GC
; slot it initializes has been written.  Two shapes from the standard library
; need a wider notion of "the instructions in between cannot observe the
; object":
;
;   * a promoted aggregate whose payload is filled by a memcpy out of a static
;     global; the source is a constant, so it cannot be the destination slot, so
;     the transfer only has to be skipped and not counted;
;   * an array-of-struct table (the UTFState table of std.unittest.prop_test)
;     whose payload words are copied out of static globals with memcpy and whose
;     reference slots are then written one by one, with the reference values
;     read from a static global through llvm.cj.gcread.static.ref.
;
; A read rooted outside the object is therefore transparent, and the layout map
; does enumerate the reference slots of an array of structs.  A transfer is not a
; slot initializing write in general - it never discharges a slot by itself, so in
; the table case it is the separate reference stores that make the initializer
; redundant - with one exception: a whole-object copy from a pointer argument of
; the function discharges every slot, because a caller-supplied pointer cannot
; name a fresh local alloca.  A transfer whose source is anything else, or the
; object itself, may read an unwritten slot and keeps the initializer, and so does
; anything that runs the collector. Self copies and whole-object argument copies
; are covered in dead-memset-full-overwrite.ll and are not repeated here.
;
; %rec is a plain aggregate: a TypeInfo header at offset 0 and two reference
; fields, 24 bytes in total.  %table mirrors the UTFState table: %tuple is
; 56 bytes, so the enclosing object is 8 (TypeInfo) + 8 (length) +
; 2 * 56 = 128 bytes, and every element holds two reference slots (at element
; offsets 8 and 32) plus two two-word payloads.

target triple = "x86_64-unknown-linux-gnu"

%rec = type { i64, i8 addrspace(1)*, i8 addrspace(1)* }

%arr = type { i8 addrspace(1)*, i64, i64 }
%utf = type { %arr, %arr }
%tuple = type { i8, i8, %utf }
%table = type { i8*, { i64, [2 x %tuple] } }
%with_vector = type { i8 addrspace(1)*, <2 x i8 addrspace(1)*> }
%nested_inner = type { i8, i8 addrspace(1)* }
%with_nested_array = type { i8 addrspace(1)*, [2 x [2 x %nested_inner]] }

%TypeInfo = type { i8 }

@"UTFState.ti" = external global %TypeInfo

; The static globals the table is filled from.
@rec_static = internal global %rec zeroinitializer
@utf_static = internal global %utf zeroinitializer
@srcp_static = internal global i8* null
@i64_static = internal global i64 0

declare void @stack_check()
declare void @sink_rec(%rec addrspace(1)*)
declare void @sink_table(%table addrspace(1)*)
declare void @sink_vector(%with_vector addrspace(1)*)
declare void @sink_nested_array(%with_nested_array addrspace(1)*)
declare void @llvm.memset.p0i8.i64(i8* writeonly, i8, i64, i1 immarg)
declare void @llvm.memcpy.p0i8.p0i8.i64(i8*, i8*, i64, i1 immarg)
declare i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)**)

; A memcpy whose source is a static global cannot read the object, so it does
; not block the scan; it is not a slot initializing write either, so the two
; reference slots still have to be written, and they are.  Every GC slot is
; covered, so the initializer is removed.

; CHECK-LABEL: define void @drop_static_memcpy_then_ref_stores
; CHECK:         [[OBJ1:%.*]] = alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %{{.*}}, i8* align 8 bitcast (%rec* @rec_static to i8*), i64 8, i1 false)
; CHECK:         [[FLD0:%.*]] = getelementptr inbounds %rec, %rec* [[OBJ1]], i64 0, i32 1
; CHECK-NEXT:    store i8 addrspace(1)* null, i8 addrspace(1)** [[FLD0]], align 8
; CHECK-NEXT:    [[FLD1:%.*]] = getelementptr inbounds %rec, %rec* [[OBJ1]], i64 0, i32 2
; CHECK-NEXT:    store i8 addrspace(1)* null, i8 addrspace(1)** [[FLD1]], align 8

define void @drop_static_memcpy_then_ref_stores(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %base, i8* align 8 bitcast (%rec* @rec_static to i8*), i64 8, i1 false)
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld0, align 8
  %fld1 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld1, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink_rec(%rec addrspace(1)* %casted)
  ret void
}

; The UTFState table: the payload words of both elements are copied out of a
; static global and both reference slots of every element are written
; separately, with the values read from the same static global.  Nothing
; between the initializer and the writes can observe the object, all four
; reference slots are covered, so the initializer is removed.

; CHECK-LABEL: define void @drop_array_static_transfer
; CHECK:         [[OBJ2:%.*]] = alloca %table
; CHECK-NOT:     call void @llvm.memset
; CHECK:         [[LEN:%.*]] = getelementptr inbounds %table, %table* [[OBJ2]], i64 0, i32 1, i32 0
; CHECK-NEXT:    store i64 2, i64* [[LEN]], align 8
; CHECK:         [[LASTG:%.*]] = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 1, i32 0))
; CHECK:         [[LASTR:%.*]] = getelementptr inbounds %tuple, %tuple* %{{.*}}, i64 0, i32 2, i32 1, i32 0
; CHECK-NEXT:    [[LASTRC:%.*]] = addrspacecast i8 addrspace(1)** [[LASTR]] to i8 addrspace(1)* addrspace(1)*
; CHECK-NEXT:    store i8 addrspace(1)* [[LASTG]], i8 addrspace(1)* addrspace(1)* [[LASTRC]], align 8

define void @drop_array_static_transfer(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %table, align 8
  %ti = bitcast %table* %obj to i8**
  store i8* bitcast (%TypeInfo* @"UTFState.ti" to i8*), i8** %ti, align 8
  %len = getelementptr inbounds %table, %table* %obj, i64 0, i32 1, i32 0
  store i64 2, i64* %len, align 8
  %e0 = getelementptr inbounds %table, %table* %obj, i64 0, i32 1, i32 1, i64 0
  %s0a = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 0, i32 0))
  %r0a = getelementptr inbounds %tuple, %tuple* %e0, i64 0, i32 2, i32 0, i32 0
  %r0ac = addrspacecast i8 addrspace(1)** %r0a to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %s0a, i8 addrspace(1)* addrspace(1)* %r0ac, align 8
  %d0a = getelementptr inbounds %tuple, %tuple* %e0, i64 0, i32 2, i32 0, i32 1
  %d0ac = bitcast i64* %d0a to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d0ac, i8* align 8 bitcast (i64* getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 0, i32 1) to i8*), i64 16, i1 false)
  %s0b = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 1, i32 0))
  %r0b = getelementptr inbounds %tuple, %tuple* %e0, i64 0, i32 2, i32 1, i32 0
  %r0bc = addrspacecast i8 addrspace(1)** %r0b to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %s0b, i8 addrspace(1)* addrspace(1)* %r0bc, align 8
  %d0b = getelementptr inbounds %tuple, %tuple* %e0, i64 0, i32 2, i32 1, i32 1
  %d0bc = bitcast i64* %d0b to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d0bc, i8* align 8 bitcast (i64* getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 1, i32 1) to i8*), i64 16, i1 false)
  %e1 = getelementptr inbounds %table, %table* %obj, i64 0, i32 1, i32 1, i64 1
  %s1a = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 0, i32 0))
  %r1a = getelementptr inbounds %tuple, %tuple* %e1, i64 0, i32 2, i32 0, i32 0
  %r1ac = addrspacecast i8 addrspace(1)** %r1a to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %s1a, i8 addrspace(1)* addrspace(1)* %r1ac, align 8
  %d1a = getelementptr inbounds %tuple, %tuple* %e1, i64 0, i32 2, i32 0, i32 1
  %d1ac = bitcast i64* %d1a to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d1ac, i8* align 8 bitcast (i64* getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 0, i32 1) to i8*), i64 16, i1 false)
  %s1b = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 1, i32 0))
  %r1b = getelementptr inbounds %tuple, %tuple* %e1, i64 0, i32 2, i32 1, i32 0
  %r1bc = addrspacecast i8 addrspace(1)** %r1b to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %s1b, i8 addrspace(1)* addrspace(1)* %r1bc, align 8
  %d1b = getelementptr inbounds %tuple, %tuple* %e1, i64 0, i32 2, i32 1, i32 1
  %d1bc = bitcast i64* %d1b to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d1bc, i8* align 8 bitcast (i64* getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 1, i32 1) to i8*), i64 16, i1 false)
  %sink = select i1 %cond, %table* %obj, %table* %obj
  %casted = addrspacecast %table* %sink to %table addrspace(1)*
  call void @sink_table(%table addrspace(1)* %casted)
  ret void
}

; The last reference slot of the last element is never written (its payload is
; still copied), so the initializer still holds the only value the GC may see
; there and has to stay.

; CHECK-LABEL: define void @keep_array_missing_slot
; CHECK:         [[OBJ3:%.*]] = alloca %table
; CHECK:         [[BASE3:%.*]] = bitcast %table* [[OBJ3]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE3]], i8 0, i64 128, i1 false)
; CHECK:         call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %{{.*}}, i8* align 8 bitcast (i64* getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 1, i32 1) to i8*), i64 16, i1 false)

define void @keep_array_missing_slot(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %table, align 8
  %ti = bitcast %table* %obj to i8**
  store i8* bitcast (%TypeInfo* @"UTFState.ti" to i8*), i8** %ti, align 8
  %len = getelementptr inbounds %table, %table* %obj, i64 0, i32 1, i32 0
  store i64 2, i64* %len, align 8
  %e0 = getelementptr inbounds %table, %table* %obj, i64 0, i32 1, i32 1, i64 0
  %s0a = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 0, i32 0))
  %r0a = getelementptr inbounds %tuple, %tuple* %e0, i64 0, i32 2, i32 0, i32 0
  %r0ac = addrspacecast i8 addrspace(1)** %r0a to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %s0a, i8 addrspace(1)* addrspace(1)* %r0ac, align 8
  %d0a = getelementptr inbounds %tuple, %tuple* %e0, i64 0, i32 2, i32 0, i32 1
  %d0ac = bitcast i64* %d0a to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d0ac, i8* align 8 bitcast (i64* getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 0, i32 1) to i8*), i64 16, i1 false)
  %s0b = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 1, i32 0))
  %r0b = getelementptr inbounds %tuple, %tuple* %e0, i64 0, i32 2, i32 1, i32 0
  %r0bc = addrspacecast i8 addrspace(1)** %r0b to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %s0b, i8 addrspace(1)* addrspace(1)* %r0bc, align 8
  %d0b = getelementptr inbounds %tuple, %tuple* %e0, i64 0, i32 2, i32 1, i32 1
  %d0bc = bitcast i64* %d0b to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d0bc, i8* align 8 bitcast (i64* getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 1, i32 1) to i8*), i64 16, i1 false)
  %e1 = getelementptr inbounds %table, %table* %obj, i64 0, i32 1, i32 1, i64 1
  %s1a = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 0, i32 0))
  %r1a = getelementptr inbounds %tuple, %tuple* %e1, i64 0, i32 2, i32 0, i32 0
  %r1ac = addrspacecast i8 addrspace(1)** %r1a to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %s1a, i8 addrspace(1)* addrspace(1)* %r1ac, align 8
  %d1a = getelementptr inbounds %tuple, %tuple* %e1, i64 0, i32 2, i32 0, i32 1
  %d1ac = bitcast i64* %d1a to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d1ac, i8* align 8 bitcast (i64* getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 0, i32 1) to i8*), i64 16, i1 false)
  %d1b = getelementptr inbounds %tuple, %tuple* %e1, i64 0, i32 2, i32 1, i32 1
  %d1bc = bitcast i64* %d1b to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d1bc, i8* align 8 bitcast (i64* getelementptr inbounds (%utf, %utf* @utf_static, i64 0, i32 1, i32 1) to i8*), i64 16, i1 false)
  %sink = select i1 %cond, %table* %obj, %table* %obj
  %casted = addrspacecast %table* %sink to %table addrspace(1)*
  call void @sink_table(%table addrspace(1)* %casted)
  ret void
}

; A source the analysis cannot resolve to an argument of this function may name
; the object itself, so the copy cannot be assumed to initialize the reference
; slots.  The load from a static global is transparent, ensuring that only the
; memcpy source check keeps the initializer.

; CHECK-LABEL: define void @keep_unknown_source
; CHECK:         [[OBJ5b:%.*]] = alloca %table
; CHECK:         [[BASE5b:%.*]] = bitcast %table* [[OBJ5b]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE5b]], i8 0, i64 128, i1 false)

define void @keep_unknown_source(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %table, align 8
  %base = bitcast %table* %obj to i8*
  %src = load i8*, i8** @srcp_static, align 8
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %base, i8* align 8 %src, i64 128, i1 false)
  %sink = select i1 %cond, %table* %obj, %table* %obj
  %casted = addrspacecast %table* %sink to %table addrspace(1)*
  call void @sink_table(%table addrspace(1)* %casted)
  ret void
}

; A transfer is not a write of a slot: the analysis only counts stores and zero
; fills as initialization, because it does not model the transferred values.
; Here the whole object is copied out of a static global and nothing else writes
; the reference slots, so the initializer stays.  (%drop_static_memcpy_then_ref_stores
; is the same function plus the two reference stores, and does drop it.)

; CHECK-LABEL: define void @keep_static_transfer_only
; CHECK:         [[OBJ7:%.*]] = alloca %rec
; CHECK:         [[BASE7:%.*]] = bitcast %rec* [[OBJ7]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE7]], i8 0, i64 24, i1 false)

define void @keep_static_transfer_only(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %base, i8* align 8 bitcast (%rec* @rec_static to i8*), i64 24, i1 false)
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink_rec(%rec addrspace(1)* %casted)
  ret void
}

; An ordinary load from a global cannot read the target and does not run the
; collector, so the following reference stores can discharge every slot.

; CHECK-LABEL: define void @drop_global_load_then_ref_stores
; CHECK:         [[OBJ8:%.*]] = alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         load i64, i64* @i64_static
; CHECK-NOT:     call void @llvm.memset
; CHECK:         ret void

define void @drop_global_load_then_ref_stores(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %v = load i64, i64* @i64_static, align 8
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld0, align 8
  %fld1 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld1, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink_rec(%rec addrspace(1)* %casted)
  ret void
}

; A load from the target exposes bytes that the initializer still owns, so the
; initializer must stay even though both reference slots are written later.

; CHECK-LABEL: define void @keep_target_load_then_ref_stores
; CHECK:         [[OBJ9:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE9:%.*]] = bitcast %rec* [[OBJ9]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE9]], i8 0, i64 24, i1 false)

define void @keep_target_load_then_ref_stores(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %header = bitcast %rec* %obj to i64*
  %v = load i64, i64* %header, align 8
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld0, align 8
  %fld1 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld1, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink_rec(%rec addrspace(1)* %casted)
  ret void
}

; The static-root read is transparent only when its argument is outside the
; target.  Reading a reference slot in the target keeps the initializer.

; CHECK-LABEL: define void @keep_target_static_read
; CHECK:         [[OBJ10:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE10:%.*]] = bitcast %rec* [[OBJ10]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE10]], i8 0, i64 24, i1 false)

define void @keep_target_static_read(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  %v = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** %fld0)
  store i8 addrspace(1)* %v, i8 addrspace(1)** %fld0, align 8
  %fld1 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld1, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink_rec(%rec addrspace(1)* %casted)
  ret void
}

; Another alloca is disjoint from the target, so a transfer from it is as
; transparent as a transfer from a global.  The separate stores cover the slots.

; CHECK-LABEL: define void @drop_other_alloca_memcpy_then_ref_stores
; CHECK:         [[OBJ11:%.*]] = alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         call void @llvm.memcpy
; CHECK-NOT:     call void @llvm.memset
; CHECK:         ret void

define void @drop_other_alloca_memcpy_then_ref_stores(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %src = alloca [24 x i8], align 8
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  %srcbase = bitcast [24 x i8]* %src to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %base, i8* %srcbase, i64 24, i1 false)
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld0, align 8
  %fld1 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld1, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink_rec(%rec addrspace(1)* %casted)
  ret void
}

; The layout map records the scalar reference but not the vector lanes.  Even
; though the scalar store discharges every mapped slot, the initializer must
; stay to protect the unenumerated vector slots.

; CHECK-LABEL: define void @keep_vector_layout
; CHECK:         [[OBJ12:%.*]] = alloca %with_vector
; CHECK-NEXT:    [[BASE12:%.*]] = bitcast %with_vector* [[OBJ12]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE12]], i8 0, i64 32, i1 false)

define void @keep_vector_layout(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %with_vector, align 8
  %fld = getelementptr inbounds %with_vector, %with_vector* %obj, i64 0, i32 0
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld, align 8
  %sink = select i1 %cond, %with_vector* %obj, %with_vector* %obj
  %casted = addrspacecast %with_vector* %sink to %with_vector addrspace(1)*
  call void @sink_vector(%with_vector addrspace(1)* %casted)
  ret void
}

; Nested arrays likewise contribute no slots to the layout map.  Covering the
; scalar reference must not hide the references in the nested array elements.

; CHECK-LABEL: define void @keep_nested_array_layout
; CHECK:         [[OBJ13:%.*]] = alloca %with_nested_array
; CHECK-NEXT:    [[BASE13:%.*]] = bitcast %with_nested_array* [[OBJ13]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE13]], i8 0, i64 72, i1 false)

define void @keep_nested_array_layout(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %with_nested_array, align 8
  %fld = getelementptr inbounds %with_nested_array, %with_nested_array* %obj, i64 0, i32 0
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld, align 8
  %sink = select i1 %cond, %with_nested_array* %obj, %with_nested_array* %obj
  %casted = addrspacecast %with_nested_array* %sink to %with_nested_array addrspace(1)*
  call void @sink_nested_array(%with_nested_array addrspace(1)* %casted)
  ret void
}
