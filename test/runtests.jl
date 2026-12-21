# --------------------------------------------------------------------------------------------------
# using Revise; import Pkg; Pkg.activate(".") # for debugging

using FinanceRoutines
using Test

import DataFrames: DataFrame, allowmissing!, AsTable,  ByRow, combine, groupby, innerjoin,
    insertcols!, leftjoin, Not, nrow, names, rename!, select, sort, subset, transform, transform!
import DataPipes: @p
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
const testsuite = [
    "KenFrench",
    "FF5",
    "WRDS",
    "betas",
    "Yields",
    "PortfolioUtils",
    "Diagnostics",
    "EventStudy",
    "CRSPDelisting",
    "LinkFunctions",
    "BuildFunctions",
    "Utilities",
    "MockWRDS",
    "Z1",
]
# suites that query WRDS (need credentials, and trigger a Duo push)
const wrds_suites = ["WRDS"]
# suites that download public data in every test; KenFrench, Yields and Z1 skip their download
# tests themselves (run_network)
const network_suites = ["FF5"]
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# Which suites to run
#   - Pkg.test(test_args=["Yields", "betas"]) runs only the named suites
#   - FINANCEROUTINES_TEST_WRDS=false skips the WRDS suites, =true requires them; when unset they
#     run only if WRDS credentials are available (env vars or the local encrypted env file)
wrds_flag = lowercase(get(ENV, "FINANCEROUTINES_TEST_WRDS", ""))
wrds_flag in ("", "true", "false") ||
    error("FINANCEROUTINES_TEST_WRDS must be true or false, got \"$wrds_flag\"")
#   - FINANCEROUTINES_TEST_NETWORK=false skips every test that downloads public data (Ken French,
#     the Fed's GSW curve and Z.1 release); unset or true runs them
network_flag = lowercase(get(ENV, "FINANCEROUTINES_TEST_NETWORK", ""))
network_flag in ("", "true", "false") ||
    error("FINANCEROUTINES_TEST_NETWORK must be true or false, got \"$network_flag\"")
run_network = network_flag != "false"

# To run file locally (where environment variables are not defined by CI)
env_file = "/Users/loulou/Documents/data/.env/.env.gpg"
if wrds_flag != "false" && isempty(get(ENV, "WRDS_USERNAME", "")) && isfile(env_file)
    io = IOBuffer(); run(pipeline(`which gpg`; stdout=io)); gpg_cmd = strip(String(take!(io)))
    io = IOBuffer();
    cmd = run(pipeline(`$gpg_cmd --decrypt $env_file`; stdout=io, stderr=devnull));
    env_WRDS = String(take!(io))
    # populate the environment variables
    for line in split(env_WRDS, "\n")
        startswith(line, "#") && continue
        isempty(strip(line)) && continue
        if contains(line, "=")
            key, value = split(line, "=", limit=2)
            ENV[strip(key)] = strip(value)
        end
    end
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
has_wrds_credentials = !isempty(get(ENV, "WRDS_USERNAME", "")) && !isempty(get(ENV, "WRDS_PWD", ""))
run_wrds = wrds_flag == "true" || (wrds_flag == "" && has_wrds_credentials)

selected = isempty(ARGS) ? testsuite : filter(in(ARGS), testsuite)
isempty(ARGS) || isempty(setdiff(ARGS, testsuite)) ||
    error("Unknown test suites: $(setdiff(ARGS, testsuite)); available: $testsuite")
run_wrds || (selected = setdiff(selected, wrds_suites))
run_network || (selected = setdiff(selected, network_suites))
@info "Running test suites: $(join(selected, ", "))" *
    (run_wrds ? "" : " (WRDS suites skipped: set FINANCEROUTINES_TEST_WRDS=true to require them)") *
    (run_network ? "" : " (downloads skipped: FINANCEROUTINES_TEST_NETWORK=false)")

@testset verbose=true "FinanceRoutines.jl" begin

    # WRDS suites need credentials: fail loudly when they were requested but are not set
    if run_wrds && !isempty(intersect(selected, wrds_suites))
        @testset "WRDS credentials" begin
            @test !isempty(get(ENV, "WRDS_USERNAME", ""))
            @test !isempty(get(ENV, "WRDS_PWD", ""))
        end
    end

    for test in selected
        println("\033[1m\033[32m  → RUNNING\033[0m: $(test)")
        include("UnitTests/$(test).jl")
        println("\033[1m\033[32m  PASSED\033[0m")
    end

end
# --------------------------------------------------------------------------------------------------
