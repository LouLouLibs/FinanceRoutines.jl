# --------------------------------------------------------------------------------------------------
# CRSPDelisting.jl
#
# Delisting-return treatment for the CRSP CIZ (2.0) monthly file.
#
# CRSP folds delisting returns into the main return series, but MthDelFlg records that this is
# not universal (see CRSP appendix FlagType_DE):
#
#   A  Amount - Return Included            delisting return IS in MthRet
#   P  Price  - Return Included            delisting return IS in MthRet
#   V  Value Partial - Return Included     IS in MthRet, but built from incomplete distributions
#   G  Gap    - Return Excluded            NOT in MthRet, though DelRet is known
#   M  Missing- Return Excluded            NOT in MthRet, and DelRet is unavailable
#   N  Not Applicable                      security was active
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# The legacy SIZ performance-related delisting set {500, 520, 551-574, 580, 584} used by
# `build_MSF!`, expressed in CIZ terms.
#
# Derived empirically by joining crsp.stkdelists to crsp.msedelist on (permno, dlstdt): every
# legacy dlstcd maps to a (DelActionType, DelReasonType) pair with 0% or 100% purity.
#
# This MUST be matched as a pair. GDR/UNAV is dlstcd 500 and is performance-related, but
# MER/UNAV (14,496 mergers), GLI/UNAV (2,682 liquidations) and GEX/UNAV (1,067 exchange moves)
# are not. Matching on the reason alone misclassifies 18,245 events.
#
# A tuple rather than a Set: these columns arrive as String1/String3/String7 from WeakRefStrings,
# and `∈` over a tuple uses `==`, which compares correctly across those string types.
const _CIZ_PERFORMANCE_DELIST_REASONS = (
    "UNAV",  # 500  reason unavailable
    "MVOT",  # 520  moved to OTC
    "SHLD",  # 551  shareholders
    "LP",    # 552  low price
    "INSC",  # 560  insufficient capital
    "INSF",  # 561  insufficient float
    "CORQ",  # 570  company request
    "DERE",  # 573  deregistration
    "BKPY",  # 574  bankruptcy
    "DELQ",  # 580  delinquent
    "FING",  # 584  financial guidelines
)

"""
    _is_performance_delisting(delactiontype, delreasontype) -> Bool

Whether a CIZ delisting event falls in the performance-related set the Shumway (1997) convention
applies to. Equivalent to legacy `dlstcd ∈ {500, 520, 551-574, 580, 584}`.
"""
_is_performance_delisting(action, reason) =
    !ismissing(action) && !ismissing(reason) &&
    action == "GDR" && reason ∈ _CIZ_PERFORMANCE_DELIST_REASONS
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    _adjust_delisting_return(mthret, mthdelflg, delret, delactiontype, delreasontype;
                             missing_delisting_return = -0.30) -> (value, source)

Delisting-adjusted return for a single security-month, together with a `Symbol` recording how it
was produced. See [`build_MSF_v2!`](@ref) for the user-facing entry point.

CIZ `DelRet` is a *within-month event* return, not a monthly total, so it **compounds** with
`mthret` rather than replacing it. This is the opposite of the legacy SIZ convention in
`build_MSF!`, and is verified against CRSP: on `A`/`P` months the compounded value reproduces
`MthRet` exactly for 98.7% / 99.1% of observations, against 4.8% / 8.4% for replacement.
"""
function _adjust_delisting_return(mthret, mthdelflg, delret, delactiontype, delreasontype;
    missing_delisting_return::Union{Real,Nothing} = -0.30)

    # No delisting this month, or CRSP already folded the delisting return into mthret.
    (ismissing(mthdelflg) || mthdelflg == "N" ||
     mthdelflg == "A" || mthdelflg == "P") && return (mthret, :crsp)

    # Partial: the delisting return is already inside mthret, but one or more distributions
    # inside it could not be valued (DelRetMissType == "MV"). Compounding delret again would
    # double-count a value that is already there, so pass through and flag the incompleteness.
    mthdelflg == "V" && return (mthret, :partial)

    # Gap: CRSP computed a delisting return but excluded it from the compounded series because
    # the valuation date is more than ten trading days from the delisting date. Compound it back.
    if mthdelflg == "G"
        ismissing(delret) && return (mthret, :unavailable)
        # no trading return this month (issue #51): the delisting return is the month's return
        return ((1 + coalesce(mthret, 0)) * (1 + delret) - 1, :delret)
    end

    # Missing: no delisting return exists. Apply the Shumway (1997) convention to
    # performance-related delistings only. The -0.30 is an estimate of the delisting return
    # itself, the same object as DelRet, so it compounds for the same reason DelRet does.
    if mthdelflg == "M" && !isnothing(missing_delisting_return) &&
        _is_performance_delisting(delactiontype, delreasontype)
        return ((1 + coalesce(mthret, 0)) * (1 + missing_delisting_return) - 1, :imputed)
    end

    # Everything else keeps CRSP's trading return. Notably we do NOT apply the legacy SIZ -1.0
    # catch-all: this bucket contains mergers (MER/UNAV) and venue changes (GDR/MVPAC), where
    # -1.0 would fabricate a total loss, and unlike SIZ the CIZ mthret always carries the real
    # trading return that -1.0 would discard.
    return (mthret, :unavailable)
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    _adjust_siz_delisting_return(ret, dlstcd, dlret; missing_delisting_return = -0.30)

Delisting-adjusted return for one legacy (SIZ) security-month; see [`build_MSF!`](@ref).
"""
function _adjust_siz_delisting_return(ret, dlstcd, dlret;
    missing_delisting_return::Union{Real,Nothing} = -0.30)

    ismissing(dlstcd) && return ret
    !ismissing(dlret) && return (1 + coalesce(ret, 0)) * (1 + dlret) - 1
    if !isnothing(missing_delisting_return) && _is_siz_performance_delisting(dlstcd)
        return (1 + coalesce(ret, 0)) * (1 + missing_delisting_return) - 1
    end
    return ret
end

# Shumway (1997) performance-related delisting codes
_is_siz_performance_delisting(dlstcd) =
    dlstcd in (500, 520, 580, 584) || 551 <= dlstcd <= 574
# --------------------------------------------------------------------------------------------------
