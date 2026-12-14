
# --------------------------------------------------------------------------------------------------
_finite_value(x) = !ismissing(x) && isfinite(x)

# Sorted panels put duplicate entity-date keys side by side.
function _check_sorted_keys(ids, dates, source)
    for i in 2:length(ids)
        if isequal(ids[i], ids[i-1]) && isequal(dates[i], dates[i-1])
            throw(ArgumentError("Multiple $source rows for ID $(ids[i]) on $(dates[i])"))
        end
    end
    return nothing
end

function check_integer(x::AbstractVector)
    for i in x
        !(typeof(i) <: Union{Missing, Number}) && return false
        ismissing(i) && continue
        isinteger(i) && continue
        return false
    end
    return true
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# Every package query goes through `_wrds_dataframe`, which reads Postgres NUMERIC columns as Float64.
# LibPQ's default is Decimals.Decimal, a BigInt per cell: about 24x slower to parse and 7x larger
# (issue #52). Float64 is exact enough for prices, returns and accounting data, and integer-valued
# columns (permno, codes) are still converted to Int afterwards by `check_integer`.
const WRDS_TYPE_MAP = Dict{Symbol,Type}(:numeric => Float64)

# Connections the import functions accept: a LibPQ connection, or a stand-in that answers queries
# itself by implementing `_wrds_dataframe` (the test suite uses one to run the imports offline).
abstract type AbstractWRDSConnection end
const WRDSConnection = Union{Connection, AbstractWRDSConnection}

function _wrds_dataframe(conn::WRDSConnection, query::AbstractString, parameters...)
    result = execute(conn, query, parameters...; type_map=WRDS_TYPE_MAP)
    try
        return DataFrame(columntable(result))
    finally
        close(result)
    end
end

function _import_progress(level, message)
    if level == :debug
        @debug message
    elseif level == :info
        @info message
    elseif level != :none
        throw(ArgumentError("logging_level must be :debug, :info or :none"))
    end
end

# clean_cols in the build functions: Decimal (and other non-Float64 float) columns become Float64,
# keeping `missing`. Data imported since v0.6 is Float64 already; this serves older downloads.
function _float64_columns!(df::AbstractDataFrame)
    for col in names(df)
        T = nonmissingtype(eltype(df[!, col]))
        (T <: AbstractFloat && T !== Float64) || continue
        df[!, col] = eltype(df[!, col]) >: Missing ?
            Union{Missing, Float64}[ismissing(x) ? missing : Float64(x) for x in df[!, col]] :
            Float64[Float64(x) for x in df[!, col]]
    end
    return df
end

# convert integer-valued numeric columns (identifiers, codes) to Int. Columns that are entirely
# missing keep their type: converting them would narrow the column to `Missing` (a short date range
# can leave e.g. msenames.naics all missing).
function _convert_integer_columns!(df::AbstractDataFrame)
    cols = [c for c in names(df)
        if nonmissingtype(eltype(df[!, c])) <: Real && any(!ismissing, df[!, c]) && check_integer(df[!, c])]
    isempty(cols) && return df
    transform!(df, cols .=> (x -> convert.(Union{Missing, Int}, x)); renamecols=false)
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    open_wrds_pg(user, password)

Open a Postgres connection on WRDS server.

!!! note "Duo Two-Factor Authentication"
    WRDS requires Duo 2FA. You may receive a push notification or need to approve
    a login request on your device. If the connection fails due to SSL/timeout,
    do NOT retry automatically — repeated attempts can trigger an account lockout.
"""
function open_wrds_pg(user::AbstractString, password::AbstractString)
    @info "Connecting to WRDS — you may receive a Duo 2FA push notification"
    try
        return Connection(_wrds_conninfo(user, password))
    catch e
        @error "WRDS connection failed. If this is an SSL/timeout error, check your network and Duo 2FA before retrying — repeated failures may lock your account." exception=(e, catch_backtrace())
        rethrow(e)
    end
end

# libpq connection string for WRDS. Values are single-quoted with `\` and `'` escaped, so a
# password like `it's` or `back\slash` reaches the server unchanged (issue #42): unescaped,
# the first fails to parse and the second silently loses its backslash (a wrong-password
# login attempt, which counts toward WRDS lockout).
_conninfo_quote(s::AbstractString) = "'" * replace(s, "\\" => "\\\\", "'" => "\\'") * "'"

function _wrds_conninfo(user::AbstractString, password::AbstractString)
    return "host=wrds-pgdata.wharton.upenn.edu port=9737 sslmode=require dbname=wrds " *
           "user=$(_conninfo_quote(user)) password=$(_conninfo_quote(password))"
end

function open_wrds_pg()
    # prompt to input
    print("Enter WRDS username: ")
    user = readline()
    password_buffer = Base.getpass("Enter WRDS password")
    password_bytes = copy(password_buffer.data[1:password_buffer.size])
    Base.shred!(password_buffer)
    try
        return open_wrds_pg(user, String(password_bytes))
    finally
        fill!(password_bytes, 0x00)  # zero out the password bytes
    end
end


"""
    with_wrds_connection(f; user="", password="")

Open a WRDS PostgreSQL connection, execute `f(conn)`, and ensure the connection is closed.

# Examples
```julia
df = with_wrds_connection(user="myuser", password="mypwd") do conn
    import_MSF(conn; date_range=(Date("2020-01-01"), Date("2023-12-31")))
end
```
"""
function with_wrds_connection(f::Function; user::AbstractString="", password::AbstractString="")
    conn = _WRDS_CONNECTOR[](user, password)
    try
        return f(conn)
    finally
        close(conn)
    end
end

# How with_wrds_connection opens a connection: prompts when `user` is empty. Held in a Ref so the
# tests can substitute a fake connection and check the connection-free wrappers offline.
_open_wrds_connection(user::AbstractString, password::AbstractString) =
    isempty(user) ? open_wrds_pg() : open_wrds_pg(user, password)
const _WRDS_CONNECTOR = Ref{Function}(_open_wrds_connection)
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    _validate_date_range(date_range; earliest, latest) -> Tuple{Date, Date}

Validate and normalize a date range. Swaps reversed dates, warns on suspicious ranges.
"""
# First dates with data: default start of the date_range keywords, so defaults don't warn
const CRSP_START = Date("1925-12-31")
const COMPUSTAT_START = Date("1950-01-01")

function _validate_date_range(date_range::Tuple{Date, Date};
    earliest::Date=Date("1925-01-01"),
    latest::Date=Dates.today() + Month(6))

    start_date, end_date = date_range
    if start_date > end_date
        @warn "Start date after end date, swapping" start_date end_date
        start_date, end_date = end_date, start_date
    end
    start_date < earliest && @warn "Start date $start_date is before earliest available data ($earliest)"
    end_date > latest && @warn "End date $end_date is in the future"
    return (start_date, end_date)
end
# --------------------------------------------------------------------------------------------------
