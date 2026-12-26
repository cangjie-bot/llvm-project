//===- CJSimpleRangeAnalysis.cpp --------------------------------*- C++ -*-===//
//
// Copyright (c) Huawei Technologies Co., Ltd. 2025. All rights reserved.
// This source file is part of the Cangjie project, licensed under Apache-2.0
// with Runtime Library Exception.
//
// See https://cangjie-lang.cn/pages/LICENSE for license information.
//
//===----------------------------------------------------------------------===//
//
// This pass implements simple range analysis for integers and floats whose
// values are integers, and optimizes CFG based on the analysis result.
//
//===----------------------------------------------------------------------===//
#include "llvm/Transforms/Scalar/CJSimpleRangeAnalysis.h"

#include "llvm/Analysis/DomTreeUpdater.h"
#include "llvm/IR/InstIterator.h"
#include "llvm/IR/PatternMatch.h"
#include "llvm/InitializePasses.h"
#include "llvm/Transforms/Scalar.h"
#include "llvm/Transforms/Utils/Local.h"
#include "llvm/Transforms/Utils/SSAUpdater.h"
#include <cstdint>

using namespace llvm;
static cl::opt<bool> EnableCJSimpleRA("enable-cj-simple-ra", cl::Hidden,
                                      cl::init(true));

constexpr unsigned BIT_WIDTH_64 = 64;

// Maximum static FAdd/FSub/PHI chain depth walked by isProvenIntegerValuedFP.
// With int32-range constants each step moves the value by at most 2^31, so a
// cap of 2^12 keeps |value| below 2^43 < 2^53, where every integer is exactly
// representable as double. Exposed as a hidden option so the lit tests can
// drive the refusal arms with small inputs.
static cl::opt<unsigned> MaxProveChainDepth(
    "cj-simple-ra-max-prove-depth", cl::Hidden, cl::init(1U << 12),
    cl::desc("Maximum FAdd/FSub/PHI chain length proven integer-valued"));

// Maximum accumulated |constant| (sum of |c_i|) allowed when modeling an
// FAdd/FSub chain as base+diff. Every proven base is bounded by 2^43, so with
// Mag <= 2^51 all partial sums stay below 2^43 + 2^51 < 2^53, where every
// integer is exactly representable as a double. Exposed as a hidden option for
// the same reason.
static cl::opt<uint64_t> MaxExactChainMag(
    "cj-simple-ra-max-exact-mag", cl::Hidden, cl::init(1ULL << 51),
    cl::desc("Maximum |constant| sum modeled exactly as base+diff"));

// Get constant int if valid.
std::pair<bool, int64_t>
CJSimpleRangeAnalysisPass::getValidConstantInteger(Value *V) {
  if (auto *CI = dyn_cast<ConstantInt>(V))
    return {true, CI->getValue().getSExtValue()};
  if (auto *CFP = dyn_cast<ConstantFP>(V)) {
    APFloat APF = CFP->getValueAPF();
    if (!APF.isIEEE() || APF.isInfinity() || !APF.isInteger() || APF.isNaN() ||
        !V->getType()->isDoubleTy())
      return {false, 0};
    double Value = APF.convertToDouble();
    // The integers represented by double are also inaccurate up to a certain
    // point. Conservatively, only double in the int32 range is considered.
    if (Value > static_cast<double>(INT32_MAX) ||
        Value < static_cast<double>(INT32_MIN))
      return {false, 0};
    return {true, static_cast<int64_t>(Value)};
  }
  return {false, 0};
}

// Return true if V is provably an integer-valued, finite, non-NaN double at
// runtime. Mapping ordered float predicates to signed integer predicates (see
// getCRs) is sound only for such values: a float comparison of an
// integer-valued double against an integer-valued double constant behaves
// exactly like the corresponding integer comparison. Values that may carry a
// fractional part or NaN (e.g. results of fdiv/fmul, loads, arguments) must
// not be modeled as integers.
bool CJSimpleRangeAnalysisPass::isProvenIntegerValuedFP(
    Value *V, unsigned Depth, unsigned *ProvenHeight) {
  // Memoize positives with the height of their proof: the verdict depends
  // only on the def subgraph of V (and LoopInfo), not on the entry depth, so
  // it is reusable across the repeated queries from simplifyBinaryInst and
  // processBasicBlock. The depth budget is a property of the query though: a
  // cached proof still consumes its height when reused deeper, and skipping
  // that would let a chain of cached subchains exceed the cap that bounds
  // |value| and the exactness of the base+diff model. Negatives are not
  // memoized: a depth-truncated walk is "unfinished", not "unprovable".
  auto Cached = ProvenIntFP.find(V);
  if (Cached != ProvenIntFP.end()) {
    if (Depth + Cached->second > MaxProveChainDepth)
      return false;
    if (ProvenHeight)
      *ProvenHeight = Cached->second;
    return true;
  }
  // Cycle cut: reaching V while its own proof is still being computed means
  // a def-cycle through phis. Such a proof can never complete (without the
  // cut it would burn the depth cap and return false), so return false
  // without caching.
  if (!ProvingIntFP.insert(V).second)
    return false;
  unsigned Height = 0;
  bool Proven = isProvenIntegerValuedFPImpl(V, Depth, Height);
  ProvingIntFP.erase(V);
  if (Proven) {
    ProvenIntFP[V] = Height;
    if (ProvenHeight)
      *ProvenHeight = Height;
  }
  return Proven;
}

bool CJSimpleRangeAnalysisPass::isProvenIntegerValuedFPImpl(Value *V,
                                                            unsigned Depth,
                                                            unsigned &Height) {
  if (Depth > MaxProveChainDepth)
    return false;
  // An integer-valued double constant in the int32 range is exact, finite and
  // not NaN (getValidConstantInteger checks all of this). It is a leaf of the
  // proof: no chain step is charged below it.
  if (getValidConstantInteger(V).first) {
    Height = 0;
    return true;
  }
  // sitofp/uitofp of an integer always yields a finite, non-NaN,
  // integer-valued double (rounding to nearest keeps integrality). Only the
  // double form is modeled, because the constants and the base+diff ledger of
  // this pass are doubles. Restrict the source width to 32 bits so that the
  // FAdd/FSub chains tracked below, with int32-range constants, cannot push
  // the value into the region where double spacing exceeds 1 and rounding
  // would absorb constants.
  if (auto *CI = dyn_cast<CastInst>(V)) {
    Type *SrcTy = CI->getOperand(0)->getType();
    bool IsIntToDouble = CI->getType()->isDoubleTy() && SrcTy->isIntegerTy() &&
                         SrcTy->getIntegerBitWidth() <= 32;
    if (IsIntToDouble)
      Height = 0;
    return IsIntToDouble;
  }
  if (auto *PN = dyn_cast<PHINode>(V)) {
    // Phi in loop header, stop.
    auto *L = LI->getLoopFor(PN->getParent());
    if (L && L->getHeader() == PN->getParent())
      return false;
    unsigned MaxIncomingHeight = 0;
    for (Value *IV : PN->incoming_values()) {
      unsigned IncomingHeight = 0;
      if (!isProvenIntegerValuedFP(IV, Depth + 1, &IncomingHeight))
        return false;
      if (IncomingHeight > MaxIncomingHeight)
        MaxIncomingHeight = IncomingHeight;
    }
    Height = MaxIncomingHeight + 1;
    return true;
  }
  // getRangeFromInitValue models FAdd/FSub with int32-range integer-valued
  // constants as base+diff. Such operations preserve integrality (the rounded
  // result of a real-number sum of integer-valued doubles is still
  // integer-valued) and stay NaN/Inf-free for the magnitudes allowed above.
  using namespace PatternMatch;
  Value *OPLHS = nullptr;
  ConstantFP *OPConstFP = nullptr;
  if (match(V, m_FAdd(m_Value(OPLHS), m_ConstantFP(OPConstFP))) ||
      match(V, m_FSub(m_Value(OPLHS), m_ConstantFP(OPConstFP)))) {
    if (!getValidConstantInteger(OPConstFP).first)
      return false;
    unsigned OperandHeight = 0;
    if (!isProvenIntegerValuedFP(OPLHS, Depth + 1, &OperandHeight))
      return false;
    Height = OperandHeight + 1;
    return true;
  }
  return false;
}

// Calculate the difference of LHS based on base value and return base.
// When Mag is non-null, accumulate the sum of |constant| along the walk,
// saturating instead of wrapping: a magnitude that cannot be bounded must
// refuse the fold rather than silently pass the cap check.
void CJSimpleRangeAnalysisPass::accumulateMag(APInt *Mag, int64_t IV) {
  if (!Mag)
    return;
  uint64_t Step =
      IV < 0 ? -static_cast<uint64_t>(IV) : static_cast<uint64_t>(IV);
  uint64_t Cur = Mag->getZExtValue();
  uint64_t Max = MaxExactChainMag.getValue();
  if (Step > Max || Cur > Max - Step)
    *Mag = APInt(64, ~0ULL); // saturate beyond any cap
  else
    *Mag = APInt(64, Cur + Step);
}

Value *CJSimpleRangeAnalysisPass::reducePHI(
    PHINode *Phi, APInt &APValue, SmallSet<Value *, 8> &Visited, APInt *Mag) {
  // Phi in loop header, stop.
  auto *L = LI->getLoopFor(Phi->getParent());
  if (L && L->getHeader() == Phi->getParent())
    return nullptr;
  Value *OriginBV = nullptr;
  APInt OriginDiff = APValue;
  // Be sure all incoming values are from same base value.
  for (unsigned I = 0, E = Phi->getNumIncomingValues(); I != E; ++I) {
    APInt TmpDiff = APValue;
    auto *BV =
        getRangeFromInitValue(Phi->getIncomingValue(I), TmpDiff, Visited, Mag);
    if (!OriginBV) {
      OriginBV = BV;
      OriginDiff = TmpDiff;
    } else if (OriginBV != BV || OriginDiff != TmpDiff) {
      return nullptr;
    }
  }
  APValue = OriginDiff;
  return OriginBV;
}

Value *CJSimpleRangeAnalysisPass::reduceBinaryOp(
    Value *LHS, int64_t IV, bool IsSub, APInt &APValue,
    SmallSet<Value *, 8> &Visited, APInt *Mag) {
  if (IsSub)
    APValue -= IV;
  else
    APValue += IV;
  accumulateMag(Mag, IV);
  return getRangeFromInitValue(LHS, APValue, Visited, Mag);
}

Value *CJSimpleRangeAnalysisPass::getRangeFromInitValue(
    Value *V, APInt &APValue, SmallSet<Value *, 8> &Visited, APInt *Mag) {
  if (!Visited.insert(V).second)
    return V; // Revisited: each value is reduced only once.
  // Phi needs to ensure that all incoming values have the same base and
  // difference.
  if (auto *Phi = dyn_cast<PHINode>(V))
    if (Value *BV = reducePHI(Phi, APValue, Visited, Mag))
      return BV;
  using namespace PatternMatch;
  Value *OPLHS;
  ConstantInt *OPConstInt;
  if (match(V, m_Add(m_Value(OPLHS), m_ConstantInt(OPConstInt))))
    return reduceBinaryOp(OPLHS, OPConstInt->getSExtValue(), /*IsSub=*/false,
                          APValue, Visited, Mag);
  if (match(V, m_Sub(m_Value(OPLHS), m_ConstantInt(OPConstInt))))
    return reduceBinaryOp(OPLHS, OPConstInt->getSExtValue(), /*IsSub=*/true,
                          APValue, Visited, Mag);
  ConstantFP *OPConstFP;
  bool IsFSub = match(V, m_FSub(m_Value(OPLHS), m_ConstantFP(OPConstFP)));
  if (IsFSub || match(V, m_FAdd(m_Value(OPLHS), m_ConstantFP(OPConstFP)))) {
    auto [Valid, IV] = getValidConstantInteger(OPConstFP);
    if (Valid)
      return reduceBinaryOp(OPLHS, IV, IsFSub, APValue, Visited, Mag);
  }
  return V; // Unmatched shape or rejected FP constant: V stays its own base.
}

std::pair<Value *, int64_t>
CJSimpleRangeAnalysisPass::checkAndGetConditionBaseDiff(BranchInst *BI,
                                                        APInt &Diff) {
  if (auto *Cmp =
          dyn_cast<CmpInst>(BI->getCondition())) { // Now only support cmp.
    Value *CmpLHS = Cmp->getOperand(0);
    Value *CmpRHS = Cmp->getOperand(1);
    Type *Ty = CmpLHS->getType();
    // Narrow integer offsets wrap at the operand width. Other types retain
    // the existing 64-bit model.
    if (Ty->isIntegerTy() && Ty->getIntegerBitWidth() < BIT_WIDTH_64)
      Diff = APInt(Ty->getIntegerBitWidth(), 0);
    // Currently, only deal with (cmp pred %x, constant integer).
    auto [Tag, IV] = getValidConstantInteger(CmpRHS);
    if (!Tag)
      return {nullptr, 0};
    SmallSet<Value *, 8> Visited;
    APInt Mag(64, 0);
    Value *Base = getRangeFromInitValue(CmpLHS, Diff, Visited, &Mag);
    // For FP comparisons, mapping the predicates to integer predicates is
    // only sound when the compared value is proven to be an integer-valued
    // double. Otherwise, values in a float open interval such as (0.0, 1.0)
    // would be wrongly treated as absent between two integer ranges
    // (e.g. "(x < 1.0) && (x > 0.0)" would be optimized to always-false).
    //
    // Relocating the constant to the base (CI - Diff, see getCRs) needs every
    // reduction step to be exact too: the base proof bounds |Base| by 2^43, so
    // with Mag below the budget every partial sum stays below 2^53. A long
    // enough chain would otherwise round while Diff keeps counting, shifting
    // the integer bound.
    if (Cmp->isFPPredicate() &&
        (!isProvenIntegerValuedFP(Base, 0) ||
         Mag.uge(APInt(64, MaxExactChainMag.getValue()))))
      return {nullptr, 0};
    return {Base, IV};
  }
  return {nullptr, 0};
}

// This function does exactly what its name implies, and in addition
// calculates the difference between the cmp comparator and its base value.
CJSimpleRangeAnalysisPass::ConditionState
CJSimpleRangeAnalysisPass::findMostRecentConditionBr(BasicBlock *BB,
                                                     BasicBlock *Succ) {
  // multi prodecessor, handle this in the future.
  //      1   2
  //       \ / \
  //        3   4
  //        |
  //        5 (curr BB)
  //       / \
  //      6   7
  while (BB->getSingleSuccessor()) {
    // BB is not which we want, just seach above.
    auto *Pred = BB->getSinglePredecessor();
    // Must be single, not unique.
    if (!Pred)
      return {nullptr, APInt(BIT_WIDTH_64, 0),
              CmpInst::Predicate::BAD_ICMP_PREDICATE, ConditionResult::UNKNOWN,
              0};
    Succ = BB;
    BB = Pred;
  }
  APInt Diff(64, 0);
  auto *BI = dyn_cast<BranchInst>(BB->getTerminator());
  if (!BI || !isa<CmpInst>(BI->getCondition()))
    return {nullptr, Diff, CmpInst::Predicate::BAD_ICMP_PREDICATE,
            ConditionResult::UNKNOWN, 0};
  assert(BI->isConditional());
  auto [Base, IV] = checkAndGetConditionBaseDiff(BI, Diff);
  ConditionResult CR = BI->getSuccessor(0) == Succ ? ConditionResult::TRUE
                                                   : ConditionResult::FALSE;
  return {Base, Diff, cast<CmpInst>(BI->getCondition())->getPredicate(), CR,
          IV};
}

// Return Prev CR and Curr CR.
std::pair<ConstantRange, ConstantRange>
CJSimpleRangeAnalysisPass::getCRs(const ConditionState &Prev,
                                  const ConditionState &Curr) {
  auto UnsignedLessCheck = [](const ConditionState &CS, ConstantRange &CR) {
    if (CS.Pred == CmpInst::ICMP_ULT || CS.Pred == CmpInst::ICMP_ULE ||
        CS.Pred == CmpInst::FCMP_ULT || CS.Pred == CmpInst::FCMP_ULE)
      CR = ConstantRange(APInt(BIT_WIDTH_64, -CS.Diff.getSExtValue()),
                         CR.getUpper());
  };
  DenseMap<unsigned, CmpInst::Predicate> FP2Int = {
      {static_cast<unsigned>(CmpInst::FCMP_OLE), CmpInst::ICMP_SLE},
      {static_cast<unsigned>(CmpInst::FCMP_OLT), CmpInst::ICMP_SLT},
      {static_cast<unsigned>(CmpInst::FCMP_OGE), CmpInst::ICMP_SGE},
      {static_cast<unsigned>(CmpInst::FCMP_OGT), CmpInst::ICMP_SGT},
      {static_cast<unsigned>(CmpInst::FCMP_OEQ), CmpInst::ICMP_EQ},
      {static_cast<unsigned>(CmpInst::FCMP_ONE), CmpInst::ICMP_NE}};
  int64_t PrevValue = Prev.CI - Prev.Diff.getSExtValue();
  int64_t CurrValue = Curr.CI - Curr.Diff.getSExtValue();
  // The pred types of prev and curr must be the same. For FP, since we are
  // guaranteed to be able to cast to an integer, we map FP pred to Integer pred
  // processing.
  if (Prev.Pred >= CmpInst::FCMP_OEQ && Prev.Pred <= CmpInst::FCMP_ONE &&
      Curr.Pred >= CmpInst::FCMP_OEQ && Curr.Pred <= CmpInst::FCMP_ONE) {
    ConstantRange CurrCR = ConstantRange::makeExactICmpRegion(
        FP2Int[Curr.Pred], APInt(64, CurrValue));
    UnsignedLessCheck(Curr, CurrCR);
    ConstantRange PrevCR = ConstantRange::getFull(64);
    if (BBValueCRs.count(Prev.BB) && BBValueCRs[Prev.BB].count(Prev.BV)) {
      PrevCR = Prev.PredCR == ConditionResult::FALSE
                   ? BBValueCRs[Prev.BB][Prev.BV].FCR
                   : BBValueCRs[Prev.BB][Prev.BV].TCR;
    } else {
      PrevCR = ConstantRange::makeExactICmpRegion(
          FP2Int[Prev.Pred], APInt(BIT_WIDTH_64, PrevValue));
      UnsignedLessCheck(Prev, PrevCR);
      if (Prev.PredCR == ConditionResult::FALSE)
        PrevCR = PrevCR.inverse();
    }
    return {PrevCR, CurrCR};
  }
  if (Prev.Pred >= CmpInst::ICMP_EQ && Prev.Pred <= CmpInst::ICMP_SLE &&
      Curr.Pred >= CmpInst::ICMP_EQ && Curr.Pred <= CmpInst::ICMP_SLE) {
    auto IsOffsetUnsignedGreater = [](const ConditionState &CS) {
      return (CS.Pred == CmpInst::ICMP_UGT || CS.Pred == CmpInst::ICMP_UGE) &&
             !CS.Diff.isZero();
    };
    // Rotating an offset UGT/UGE range requires wrapped-range handling.
    // Refuse to prove either comparison rather than losing wrapped inputs.
    if (IsOffsetUnsignedGreater(Prev) || IsOffsetUnsignedGreater(Curr))
      return {ConstantRange::getFull(64), ConstantRange::getFull(64)};
    const unsigned IntWidth = Prev.Diff.getBitWidth();
    // Rotate the exact region of the original constant by -Diff at the
    // operand width so wrapped inputs are kept for every integer width.
    auto MakeIntegerRegion = [IntWidth](const ConditionState &CS) {
      return ConstantRange::makeExactICmpRegion(CS.Pred, APInt(IntWidth, CS.CI))
          .subtract(CS.Diff);
    };
    ConstantRange CurrCR = MakeIntegerRegion(Curr);
    ConstantRange PrevCR = ConstantRange::getFull(IntWidth);
    if (BBValueCRs.count(Prev.BB) && BBValueCRs[Prev.BB].count(Prev.BV)) {
      PrevCR = Prev.PredCR == ConditionResult::FALSE
                   ? BBValueCRs[Prev.BB][Prev.BV].FCR
                   : BBValueCRs[Prev.BB][Prev.BV].TCR;
    } else {
      PrevCR = MakeIntegerRegion(Prev);
      if (Prev.PredCR == ConditionResult::FALSE)
        PrevCR = PrevCR.inverse();
    }

    return {PrevCR, CurrCR};
  }

  return {ConstantRange::getFull(64), ConstantRange::getFull(64)};
}

void CJSimpleRangeAnalysisPass::rewriteUses(
    BasicBlock *BB, BasicBlock *NewBB,
    DenseMap<Instruction *, Instruction *> &InstMapping) {
  SmallVector<Use *, 8> RewriteInsts;
  for (auto BI = BB->begin(), BE = std::prev(BB->end()); BI != BE; ++BI) {
    for (auto &U : BI->uses()) {
      auto *User = dyn_cast<Instruction>(U.getUser());
      if (User && User->getParent() != BB)
        RewriteInsts.push_back(&U);
    }
    SSAUpdater SSAUpdate;
    SSAUpdate.Initialize(BI->getType(), BI->getName());
    SSAUpdate.AddAvailableValue(BB, &*BI);
    SSAUpdate.AddAvailableValue(NewBB, InstMapping[&*BI]);
    while (!RewriteInsts.empty())
      SSAUpdate.RewriteUse(*RewriteInsts.pop_back_val());
  }
}

// The initial state is Pred->BB->Succ, after this function, the state is
// Pred->New->Succ.
void CJSimpleRangeAnalysisPass::createJumpBB(BasicBlock *Pred, BasicBlock *BB,
                                             BasicBlock *Succ) {
  BasicBlock *NewBB = BasicBlock::Create(
      BB->getContext(), BB->getName() + ".split", BB->getParent(), BB);
  DenseMap<Instruction *, Instruction *> InstMapping;
  auto BI = BB->begin();
  auto BE = std::prev(BB->end());
  // Clone phi node of BB into NewBB.
  for (; PHINode *PN = dyn_cast<PHINode>(BI); ++BI) {
    auto *NewPN =
        PHINode::Create(PN->getType(), 1, PN->getName() + ".split", NewBB);
    NewPN->addIncoming(PN->getIncomingValueForBlock(Pred), Pred);
    InstMapping[PN] = NewPN;
  }
  // Clone other instructions. Some instructions may be redundant, which will be
  // removed in later pass.
  for (; BI != BE; ++BI) { // The last instruction is terminator.
    Instruction *NewI = BI->clone();
    NewBB->getInstList().push_back(NewI);
    InstMapping[&*BI] = NewI;
    // Update operand of NewI.
    for (unsigned I = 0, E = BI->getNumOperands(); I != E; ++I) {
      auto *Inst = dyn_cast<Instruction>(BI->getOperand(I));
      if (Inst == nullptr) {
        continue;
      }
      auto Iter = InstMapping.find(Inst);
      if (Iter != InstMapping.end())
        NewI->setOperand(I, Iter->second);
    }
  }
  // Create terminator instruction of NewBB, and add incoming value of phi in
  // Succ.
  BranchInst::Create(Succ, NewBB);
  for (auto &PN : Succ->phis()) {
    Value *V = PN.getIncomingValueForBlock(BB);
    if (auto *I = dyn_cast<Instruction>(V)) {
      auto Iter = InstMapping.find(I);
      if (Iter != InstMapping.end())
        V = Iter->second;
    }
    PN.addIncoming(V, NewBB);
  }
  // Last, update terminator of Pred, jump to NewBB instead of BB. This must be
  // done at the end, because doing it early will cause the phi information in
  // the BB to be lost.
  auto *TI = Pred->getTerminator();
  for (unsigned I = 0, E = TI->getNumSuccessors(); I != E; ++I) {
    if (TI->getSuccessor(I) == BB) {
      BB->removePredecessor(Pred, true); // Must be true, rewrite need it.
      TI->setSuccessor(I, NewBB);
    }
  }
  // Rewrite uses of instructions in BB outside.
  rewriteUses(BB, NewBB, InstMapping);
  // Do a quick simplify, delete dead instruction.
  SimplifyInstructionsInBlock(NewBB);
}

// return
//  - 0: condition of curr is always false
//  - 1: condition of curr is always true
//  - 2: condition of curr is unknown
CJSimpleRangeAnalysisPass::ConditionResult
CJSimpleRangeAnalysisPass::getConditionResult(const ConditionState &Prev,
                                              const ConditionState &Curr) {
  // Optimization is possible only when the base of the compared value is the
  // same.
  if (Prev.BV != Curr.BV)
    return ConditionResult::UNKNOWN;
  auto [PrevCR, CurrCR] = getCRs(Prev, Curr);
  assert(Prev.PredCR != ConditionResult::UNKNOWN);
  if (PrevCR.isFullSet() || CurrCR.isFullSet())
    return ConditionResult::UNKNOWN;
  if (CurrCR.contains(PrevCR))
    return ConditionResult::TRUE;
  if (CurrCR.inverse().contains(PrevCR))
    return ConditionResult::FALSE;
  return ConditionResult::UNKNOWN;
}

// For a BB with only one precursor, record the value range info of the BB
// exit. The BB with multiple predecessors and multiple successors is not
// processed because there are too many combinations.
void CJSimpleRangeAnalysisPass::updateBBValueCRs(
    BasicBlock *BB, MapVector<BasicBlock *, ConditionState> &PredInfo,
    ConditionState &CurrCS) {
  auto *Single = BB->getSinglePredecessor();
  if (!Single)
    return;
  for (auto &[PredBB, CS] : PredInfo) {
    if (!CS.BV || CurrCS.BV != CS.BV || PredBB != Single)
      continue;
    auto [PredCR, CurrCR] = getCRs(CS, CurrCS);
    if (PredCR.isFullSet() || CurrCR.isFullSet())
      return;
    BBValueCRs[BB][CurrCS.BV].TCR = CurrCR.intersectWith(PredCR);
    BBValueCRs[BB][CurrCS.BV].FCR = CurrCR.inverse().intersectWith(PredCR);
  }
  return;
}

bool CJSimpleRangeAnalysisPass::processBasicBlock(BasicBlock &BB) {
  auto *BI = dyn_cast<BranchInst>(BB.getTerminator());
  if (!BI || BI->isUnconditional())
    return false;
  // Loop header can not be jumped.
  if (auto *Loop = LI->getLoopFor(&BB))
    if (Loop->getHeader() == &BB)
      return false;
  APInt Diff(64, 0);
  // Get base value and difference of cmp lhs, and constant integer of cmp rhs.
  auto [BV, IV] = checkAndGetConditionBaseDiff(BI, Diff);
  if (!BV)
    return false;
  assert(isa<CmpInst>(BI->getCondition()) &&
         "Base is valid, and condition must be Cmp");
  auto *Cmp = cast<CmpInst>(BI->getCondition());
  CmpInst::Predicate Pred = Cmp->getPredicate();
  // Traverse each edge that reaches BB through conditional br and check
  // whether the condition of BB is true for each edge.
  //            bb0 (we find this basic block)
  //           /  \
  //          bb1  bb2 (maybe create an edge from bb2 to bb5)
  //           \  /
  //            bb3 (BB)
  //           /  \
  //         bb4  bb5
  MapVector<BasicBlock *, ConditionState> PredInfo;
  for (auto *PredBB : predecessors(&BB)) {
    auto *L = LI->getLoopFor(PredBB);
    if (L && L->isLoopLatch(PredBB)) // Latch may refresh all values in Loop.
      continue;
    auto TP = findMostRecentConditionBr(PredBB, &BB);
    TP.BB = PredBB;
    PredInfo[PredBB] = TP;
  }
  bool Changed = false;
  ConditionState CurrCS = {BV, Diff, Pred, ConditionResult::UNKNOWN, IV, &BB};
  for (auto &[PredBB, CS] : PredInfo) {
    if (!CS.BV)
      continue;
    ConditionResult CR = getConditionResult(CS, CurrCS);
    if (CR == ConditionResult::UNKNOWN)
      continue;
    createJumpBB(PredBB, &BB, BI->getSuccessor(static_cast<unsigned>(CR) == 0));
    Changed = true;
  }
  updateBBValueCRs(&BB, PredInfo, CurrCS);
  return Changed;
}

// %0 = fadd double %n, -2.000000e+00
// %1 = fadd double %0, -2.000000e+00
// => %1 = fadd double %n, -4.000000e+00
// For integers this reassociation is exact modulo the operand width. Do not
// inherit nsw/nuw when folding a chain: an earlier operation may wrap in the
// opposite direction even when the operation being folded has those flags.
// For strict-FP floats it is NOT generally sound:
// (round(round(x + c1) + c2)) != round(x + c1 + c2) can differ, so the fold
// is applied only when it is provably exact -- the base is a proven
// integer-valued double and the accumulated |constant| stays under
// MaxExactChainMag so every partial sum is exactly representable. See
// InstCombine's FAddCombine, which likewise refuses such folds without
// explicit 'reassoc'+'nsz' fast-math flags.
bool CJSimpleRangeAnalysisPass::simplifyBinaryInst(Function &F) {
  bool Changed = false;
  SmallMapVector<Instruction *, std::pair<Value *, int64_t>, 8> DeadInsts;
  for (auto &I : instructions(F)) {
    if (auto *BO = dyn_cast<BinaryOperator>(&I)) {
      APInt Diff(64, 0);
      APInt Mag(64, 0);
      SmallSet<Value *, 8> Visited;
      Value *V = getRangeFromInitValue(&I, Diff, Visited, &Mag);
      if (V && V != &I) {
        if (!BO->getType()->isIntegerTy() &&
            (!isProvenIntegerValuedFP(V, 0) ||
             Mag.uge(APInt(64, MaxExactChainMag.getValue()))))
          continue;
        DeadInsts[&I] = {V, Diff.getSExtValue()};
      }
    }
  }
  for (auto [I, Info] : DeadInsts) {
    if (!I->getType()->isIntegerTy() && Info.second == 0)
      // A zero diff cannot be rebuilt: the ledger cannot represent -0.0
      // and cannot tell a sign-preserving zero constant (fsub x, +0.0 ==
      // x + (-0.0)) from cancelling non-zero constants (RN gives +0.0).
      // Keep the original IR; it is sound as written.
      continue;
    auto OP = I->getOpcode() == Instruction::FAdd ||
                      I->getOpcode() == Instruction::FSub
                  ? Instruction::FAdd
                  : Instruction::Add;
    auto *CV = I->getOpcode() == Instruction::FAdd ||
                       I->getOpcode() == Instruction::FSub
                   ? ConstantFP::get(Info.first->getType(),
                                     static_cast<double>(Info.second))
                   : ConstantInt::get(Info.first->getType(), Info.second);
    auto *New = BinaryOperator::Create(OP, Info.first, CV, "", I);
    // A plain add with an unchanged LHS is not reassociated, so its own flags
    // remain valid. A sub or any reduced chain must not propagate them.
    if (I->getOpcode() == Instruction::Add && Info.first == I->getOperand(0)) {
      New->setHasNoSignedWrap(I->hasNoSignedWrap());
      New->setHasNoUnsignedWrap(I->hasNoUnsignedWrap());
    }
    I->replaceAllUsesWith(New);
    I->eraseFromParent();
    Changed = true;
  }
  return Changed;
}

// Dead blocks may cause pass to enter an infinite loop in
// getRangeFromInitValue, must be removed before analysis. For example, a dead
// loop contains the instruction %n = add i64%n, 1.
static bool removeDeadBlocks(Function &F, DominatorTree *DT) {
  DomTreeUpdater DTU(DT, DomTreeUpdater::UpdateStrategy::Lazy);
  return removeUnreachableBlocks(F, DT ? &DTU : nullptr);
}

bool CJSimpleRangeAnalysisPass::runImpl(Function &F, LoopInfo &LI,
                                        DominatorTree &DT) {
  if (!EnableCJSimpleRA)
    return false;
  this->LI = &LI;
  bool Changed;
  bool EverChanged = false;
  EverChanged |= removeDeadBlocks(F, &DT);
  EverChanged |= simplifyBinaryInst(F);
  // simplifyBinaryInst erased the instructions it folded, and the proofs it
  // issued may have memoized some of them. Drop the cache so that no stale
  // Value* key survives into the fixpoint loop.
  ProvenIntFP.clear();
  ProvingIntFP.clear();
  do {
    Changed = false;
    for (auto &BB : F) // Simplify RangeAnalysis
      Changed |= processBasicBlock(BB);
    EverChanged |= Changed;
  } while (Changed);
  BBValueCRs.clear(); // Must clear it.
  ProvenIntFP.clear();
  ProvingIntFP.clear();
  return EverChanged;
}

PreservedAnalyses CJSimpleRangeAnalysisPass::run(Function &F,
                                                 FunctionAnalysisManager &AM) {
  auto &LI = AM.getResult<LoopAnalysis>(F);
  auto &DT = AM.getResult<DominatorTreeAnalysis>(F);
  bool Changed = runImpl(F, LI, DT);
  if (Changed)
    return PreservedAnalyses::none();
  return PreservedAnalyses::all();
}

namespace {
class CJSimpleRangeAnalysis : public FunctionPass {
  CJSimpleRangeAnalysisPass Impl;

public:
  static char ID;
  explicit CJSimpleRangeAnalysis() : FunctionPass(ID) {
    initializeCJSimpleRangeAnalysisPass(*PassRegistry::getPassRegistry());
  }
  ~CJSimpleRangeAnalysis() = default;

  bool runOnFunction(Function &F) override {
    auto &LI = this->getAnalysis<LoopInfoWrapperPass>(F).getLoopInfo();
    auto &DT = this->getAnalysis<DominatorTreeWrapperPass>(F).getDomTree();
    return Impl.runImpl(F, LI, DT);
  }

  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AU.addRequired<LoopInfoWrapperPass>();
    AU.addRequired<DominatorTreeWrapperPass>();
  }
};
} // namespace

char CJSimpleRangeAnalysis::ID = 0;

FunctionPass *llvm::createCJSimpleRangeAnalysis() {
  return new CJSimpleRangeAnalysis();
}

INITIALIZE_PASS(CJSimpleRangeAnalysis, "cj-simple-range-analysis",
                "Cangjie simple range analysis.", false, false)
