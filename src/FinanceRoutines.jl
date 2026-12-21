module FinanceRoutines


# --------------------------------------------------------------------------------------------------
import BazerData: tlag
import CSV
import DataFrames: AbstractDataFrame, AsTable, DataFrame, DataFrameRow, ByRow, combine, groupby, ncol, nrow,
  nonunique, passmissing, Not, rename!, select, select!, subset, subset!, transform!, leftjoin, unique, disallowmissing!,
  disallowmissing,
  metadata!
import Dates: Dates, Date, Day, Month, year
import DataFrames: leftjoin!
import Downloads
import FlexiJoins
using FlexiJoins: by_key, by_pred
import IntervalSets:(..)
import LibPQ: LibPQ, LibPQ.execute, LibPQ.Connection
import LinearAlgebra: ColumnNorm, I, Symmetric, cholesky!, issuccess, ldiv!, opnorm, qr
import PeriodicalDates: MonthlyDate, QuarterlyDate, quarter
import Roots
import Statistics: mean
import Tables: columntable
import WeakRefStrings: String3, String7, String15
import ZipFile
# import ZipFile: ZipFile.Reader

# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# Source files
include("Utilities.jl")              # generic helpers (date ranges, sorted keys, finite values)

# public data: Fama-French, GSW yield curve, Z.1 Financial Accounts
include("public/Download.jl")
include("public/ImportFamaFrench.jl")
include("public/GSWParameters.jl")
include("public/GSWImport.jl")
include("public/GSWCurves.jl")
include("public/GSWDataFrames.jl")
include("public/ImportZ1.jl")
include("public/Z1CuratedSets.jl")

# WRDS: CRSP, Compustat and the link between them
include("wrds/WRDS.jl")
include("wrds/CRSPDelisting.jl")
include("wrds/ImportCRSP.jl")
include("wrds/ImportComp.jl")
include("wrds/LinkCRSPComp.jl")

# analytics
include("analytics/BondPricing.jl")
include("analytics/RollingBetas.jl")
include("analytics/PortfolioUtils.jl")
include("analytics/Diagnostics.jl")
include("analytics/EventStudy.jl")
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# List of exported functions

# Yields on Treasuries
export import_gsw_parameters # basic data import function
export GSWParameters         # the GSW type of yield curve calculations
export gsw_yield, gsw_price, gsw_forward_rate, gsw_yield_curve, gsw_price_curve, 
    gsw_return, gsw_excess_return, gsw_curve_snapshot
export gsw_add_yields!, gsw_add_prices!, gsw_add_returns!, gsw_add_excess_returns!
# Bond yields
export bond_yield, bond_yield_excel

# Fama-French data
export import_FF3, import_FF5, import_FF_momentum

# Federal Reserve Z.1 Financial Accounts (flow of funds)
export Z1Release, z1_release, import_Z1, z1_metadata, z1_search
export z1_curated_sets, z1_curated_set

# WRDS
# -- connection
export open_wrds_pg, with_wrds_connection
# -- CRSP
export import_MSF, import_MSF_v2    # import Monthly Stock File
export import_DSF, import_DSF_v2    # import Daily Stock File
export build_MSF, build_MSF!        # clean Monthly Stock File
export build_MSF_v2, build_MSF_v2!  # clean Monthly Stock File (CIZ), adds delisting adjustment
# -- Funda
export import_Funda
export build_Funda!, build_Funda
# -- Link
export import_ccm_link
export add_permno_to_funda, add_gvkey_to_msf
export link_Funda, link_MSF    # deprecated

# More practical functions
export calculate_rolling_betas
export calculate_portfolio_returns
export diagnose
export event_study
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
end
