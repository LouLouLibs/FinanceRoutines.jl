# ImportZ1.jl

# Federal Reserve Z.1 Financial Accounts of the United States (flow of funds)
#
# One release is one zip: csv/<table>.csv holds the data (a date column, then one column per
# series) and data_dictionary/<table>.txt describes each column, in the same order, one
# tab-separated row per column. Columns are matched to dictionary rows by position; the header
# text is only checked, because some older tables leave the frequency suffix out of the header
# and many tables repeat a column.
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
const Z1_BASE_URL     = "https://www.federalreserve.gov/releases/z1"
const Z1_CURRENT_URL  = "$Z1_BASE_URL/current/z1_csv_files.zip"
const Z1_CHANGES_URL  = "$Z1_BASE_URL/current/z1_code_changes.txt"
const Z1_RELEASES_URL = "$Z1_BASE_URL/release-dates.htm"
# Archived releases follow Z1_BASE_URL/YYYYMMDD/z1_csv_files.zip, with one exception
const Z1_URL_EXCEPTIONS = Dict(Date(2016, 6, 9) => "$Z1_BASE_URL/z1-csv-20160617.zip")

const Z1_CODE_REGEX = r"^([A-Z]{2})(\d{9})(?:\.([AQ]))?$"

# The unit strings the dictionaries use (the same 11 in every 2026 release), keyed in lowercase.
# unit, scale (multiply by it to get the unit's base: dollars or percent), measure,
# seasonally adjusted, annual rate
const Z1_UNITS = Dict(
    "millions of dollars; transactions, not seasonally adjusted" =>
        ("millions of dollars", 1e6, "transactions", false, false),
    "millions of dollars; transactions at a seasonally adjusted annual rate" =>
        ("millions of dollars", 1e6, "transactions", true, true),
    "millions of dollars; amounts outstanding end of period, not seasonally adjusted" =>
        ("millions of dollars", 1e6, "level", false, false),
    "millions of dollars; amounts outstanding end of period, market value, not seasonally adjusted" =>
        ("millions of dollars", 1e6, "level, market value", false, false),
    "millions of dollars; amounts outstanding end of period, seasonally adjusted" =>
        ("millions of dollars", 1e6, "level", true, false),
    "millions of dollars; revaluation" =>
        ("millions of dollars", 1e6, "revaluation", false, false),
    "millions of dollars; other changes in volume of assets" =>
        ("millions of dollars", 1e6, "other volume change", false, false),
    "millions of dollars; change in unadjusted amounts outstanding end of period" =>
        ("millions of dollars", 1e6, "change in level", false, false),
    "percent change" =>
        ("percent", 1.0, "percent", missing, false),
    "percent growth rate, seasonally adjusted annual rate" =>
        ("percent", 1.0, "growth rate", true, true),
)
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    Z1Release

One release of the Federal Reserve's Z.1 Financial Accounts, read into memory.

Create it with [`z1_release`](@ref), then pass it to [`import_Z1`](@ref), [`z1_metadata`](@ref)
and [`z1_search`](@ref), as the WRDS functions take a connection. Every call on the same
`Z1Release` reads the same vintage.

Fields (read-only):
- `source`: the URL or local path the release was read from
- `release`: the release date for a pinned vintage, `:current`, or `nothing` for a local file
- `reference_quarter`: the last quarter with data (e.g. `QuarterlyDate("2026-Q3")`)
- `saved_path`: where the zip was kept on disk, or `nothing`
"""
struct Z1Release
    source::String
    release::Union{Date, Symbol, Nothing}
    reference_quarter::Union{QuarterlyDate, Nothing}
    saved_path::Union{String, Nothing}
    tables::Dict{String, String}             # table file name (no extension) => csv text
    dictionary::DataFrame                    # one row per data column of every table
    parsed::Dict{String, Any}                # cache of parsed tables
end

function Base.show(io::IO, z1::Z1Release)
    rel = z1.release isa Date ? "release of $(z1.release)" :
          z1.release === :current ? "current release" : "local file"
    ref = isnothing(z1.reference_quarter) ? "" : ", data through $(z1.reference_quarter)"
    n_series = length(unique(z1.dictionary.series))
    print(io, "Z1Release($rel$ref, $(length(z1.tables)) tables, $n_series series)")
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    z1_release(release=:current; dir=nothing, refresh=false) -> Z1Release

Get one release of the Federal Reserve's Z.1 Financial Accounts (flow of funds) and read it.

# Arguments
- `release`: which release to read
  - `:current` (default): the latest release, from the Fed's website
  - a `Date`: an archived release, by its publication date (e.g. `Date(2026, 9, 11)`); the list is
    at $Z1_RELEASES_URL
  - a `String`: the path of a zip already on disk (e.g. one saved with `dir`), read offline
- `dir`: a directory to keep the downloaded zip in. An archived release is saved as
  `z1_YYYYMMDD.zip` and reused on later calls; the current release is saved as
  `z1_<quarter>.zip` (e.g. `z1_2026Q3.zip`) and downloaded again on every call.
- `refresh`: download an archived release again even if `dir` already holds it.

# Returns
- A [`Z1Release`](@ref) to pass to [`import_Z1`](@ref), [`z1_metadata`](@ref) and
  [`z1_search`](@ref).

# Examples
```julia
z1 = z1_release()                                     # current release
z1 = z1_release(Date(2026, 9, 11); dir="data/z1")     # archived release, kept on disk
z1 = z1_release("data/z1/z1_20260911.zip")            # read offline from that copy
```

# Notes
- Each release revises past values. To reproduce results, pin a release date or keep the zip.
- A failed download of a pinned release is an error; it never falls back to another release.
- Tested on the releases of 2026 (both the old table layout and the one introduced in June 2026).
- The download is a zip of about 8 MB.
"""
function z1_release(release::Union{Symbol, Date, AbstractString}=:current;
    dir::Union{Nothing, AbstractString}=nothing, refresh::Bool=false)

    check = _check_zip(["csv/", "data_dictionary/"])

    if release isa AbstractString
        isfile(release) || throw(ArgumentError("No Z.1 zip at \"$release\". To download an " *
            "archived release, pass its date, e.g. z1_release(Date(2026, 9, 11))"))
        check(release)
        return _read_z1_zip(release; source=String(release), release=nothing)
    end

    if release isa Symbol
        release === :current || throw(ArgumentError(
            "release must be :current, a Date, or the path of a zip; got :$release"))
        file = _fetch(Z1_CURRENT_URL; check=check)
        try
            z1 = _read_z1_zip(file; source=Z1_CURRENT_URL, release=:current)
            isnothing(dir) && return z1
            ref = isnothing(z1.reference_quarter) ? "unknown" :
                replace(string(z1.reference_quarter), "-" => "")
            saved = joinpath(dir, "z1_$(ref).zip")
            mkpath(dir)
            cp(file, saved; force=true)
            return _with_saved_path(z1, saved)
        finally
            rm(file; force=true)
        end
    end

    # a pinned, archived release
    url = get(Z1_URL_EXCEPTIONS, release,
        "$Z1_BASE_URL/$(Dates.format(release, "yyyymmdd"))/z1_csv_files.zip")
    path = isnothing(dir) ? nothing : joinpath(dir, "z1_$(Dates.format(release, "yyyymmdd")).zip")
    file = try
        _fetch(url; path=path, refresh=refresh, check=check)
    catch e
        throw(ErrorException("Could not get the Z.1 release of $release from $url. " *
            "Check the date against the list of releases at $Z1_RELEASES_URL\n  cause: " *
            sprint(showerror, e)))
    end
    try
        z1 = _read_z1_zip(file; source=url, release=release)
        return isnothing(path) ? z1 : _with_saved_path(z1, path)
    finally
        isnothing(path) && rm(file; force=true)
    end
end

_with_saved_path(z1::Z1Release, path) = Z1Release(z1.source, z1.release, z1.reference_quarter,
    String(path), z1.tables, z1.dictionary, z1.parsed)
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# Reading a release
# --------------------------------------------------------------------------------------------------
function _read_z1_zip(file::AbstractString; source::String, release)
    csvs = Dict{String, String}()
    dicts = Dict{String, String}()
    _with_zip(file) do reader
        for f in reader.files
            m = match(r"^csv/([^/]+)\.csv$"i, f.name)
            if !isnothing(m)
                csvs[m.captures[1]] = read(f, String)
                continue
            end
            m = match(r"^data_dictionary/([^/]+)\.txt$"i, f.name)
            isnothing(m) || (dicts[m.captures[1]] = read(f, String))
        end
    end
    isempty(csvs) && throw(ErrorException("No csv/ tables in the Z.1 zip $source"))

    dictionary = _z1_dictionary(csvs, dicts)
    tables = Dict(t => csvs[t] for t in unique(dictionary.table))
    return Z1Release(source, release, _z1_reference_quarter(tables), nothing,
        tables, dictionary, Dict{String, Any}())
end


# One row per data column of every table: series, description, units, table, column, location
function _z1_dictionary(csvs::Dict{String, String}, dicts::Dict{String, String})
    series = String[]; description = String[]; units = String[]
    table = String[]; column = Int[]; location = String[]; table_title = String[]

    for name in sort!(collect(keys(csvs)))
        if !haskey(dicts, name)
            @warn "Z.1 table $name has no data dictionary; it is skipped"
            continue
        end
        header = _z1_split_csv_line(_z1_first_line(csvs[name]))
        rows = [r for r in split(dicts[name], '\n') if !isempty(strip(r))]
        length(rows) == length(header) - 1 || throw(ErrorException(
            "Z.1 table $name: $(length(header) - 1) data columns but $(length(rows)) dictionary rows"))

        for (i, row) in enumerate(rows)
            # code, description, location, table title, units; one row has an extra empty field
            fields = [strip(f) for f in split(rstrip(row, '\r'), '\t') if !isempty(strip(f))]
            length(fields) >= 5 || throw(ErrorException(
                "Z.1 dictionary $name, row $i: expected 5 tab-separated fields, got $(length(fields))"))
            code = uppercase(fields[1])
            m = match(Z1_CODE_REGEX, code)
            (isnothing(m) || isnothing(m.captures[3])) && throw(ErrorException(
                "Z.1 dictionary $name, row $i: unexpected series code \"$code\""))
            # the header must name the same series, with or without the frequency suffix
            h = uppercase(strip(header[i + 1]))
            (h == code || h * "." * m.captures[3] == code) || throw(ErrorException(
                "Z.1 table $name, column $(i + 1): header \"$h\" does not match dictionary \"$code\""))

            push!(series, code); push!(description, fields[2]); push!(location, fields[3])
            push!(table_title, fields[end - 1]); push!(units, fields[end])
            push!(table, name); push!(column, i + 1)
        end
    end
    return DataFrame(series=series, description=description, units=units, table=table,
        table_title=table_title, location=location, column=column)
end


_z1_first_line(s::AbstractString) = (i = findfirst('\n', s); rstrip(isnothing(i) ? s : s[1:prevind(s, i)], '\r'))

function _z1_split_csv_line(line::AbstractString)
    occursin('"', line) && throw(ErrorException("Unexpected quoted field in a Z.1 table: $(first(line, 80))"))
    return split(line, ',')
end


function _z1_reference_quarter(tables::Dict{String, String})
    best = nothing
    for text in values(tables)
        lines = split(rstrip(text), '\n')
        length(lines) < 2 && continue
        d = strip(first(split(lines[end], ',')))
        m = match(r"^(\d{4}):Q([1-4])$", d)
        isnothing(m) && continue
        q = QuarterlyDate(parse(Int, m.captures[1]), parse(Int, m.captures[2]))
        best = isnothing(best) || q > best ? q : best
    end
    return best
end


# Parse one table: its period strings and its value columns (positional). Cached per release.
function _z1_table(z1::Z1Release, name::String)
    get!(z1.parsed, name) do
        lines = [rstrip(l, '\r') for l in split(z1.tables[name], '\n') if !isempty(strip(l))]
        header = _z1_split_csv_line(lines[1])
        ncol = length(header)
        periods = Vector{String}(undef, length(lines) - 1)
        values = [Vector{Union{Missing, Float64}}(undef, length(lines) - 1) for _ in 2:ncol]
        for (r, line) in enumerate(@view lines[2:end])
            fields = _z1_split_csv_line(line)
            length(fields) == ncol || throw(ErrorException(
                "Z.1 table $name, data row $r: $(length(fields)) fields, expected $ncol"))
            periods[r] = strip(fields[1])
            for c in 2:ncol
                values[c - 1][r] = _z1_parse_value(fields[c], name, r)
            end
        end
        (periods=periods, values=values)
    end
end

# "ND" (no data) is the only missing marker. -999 and -9999 are real values in Z.1.
function _z1_parse_value(s::AbstractString, table, row)
    t = strip(s)
    t == "ND" && return missing
    v = tryparse(Float64, t)
    isnothing(v) && throw(ErrorException(
        "Z.1 table $table, data row $row: cannot read \"$t\" as a number"))
    return v
end


# "2026:Q3" => QuarterlyDate(2026, 3); "2025" => 2025
function _z1_period(s::AbstractString, frequency::Symbol)
    if frequency === :quarterly
        m = match(r"^(\d{4}):Q([1-4])$", s)
        isnothing(m) && throw(ErrorException("Unexpected Z.1 quarter \"$s\""))
        return QuarterlyDate(parse(Int, m.captures[1]), parse(Int, m.captures[2]))
    else
        m = match(r"^(\d{4})$", s)
        isnothing(m) && throw(ErrorException("Unexpected Z.1 year \"$s\""))
        return parse(Int, m.captures[1])
    end
end

# Last day of a period, for date_range filtering (levels are measured at the end of the period)
_z1_period_end(q::QuarterlyDate) = Dates.lastdayofmonth(Date(year(Date(q)), 3 * quarter(q), 1))
_z1_period_end(y::Int) = Date(y, 12, 31)
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# Requests: codes, names, frequency
# --------------------------------------------------------------------------------------------------
# Parse "fl152090005", "FL152090005.Q", ... into ("FL152090005", 'Q' or nothing)
function _z1_parse_code(code::AbstractString)
    m = match(Z1_CODE_REGEX, uppercase(strip(code)))
    isnothing(m) && throw(ArgumentError("\"$code\" is not a Z.1 series code. Codes are two " *
        "letters and nine digits, with an optional frequency suffix: \"FL152090005\" or \"FL152090005.Q\""))
    return (m.captures[1] * m.captures[2], m.captures[3])
end

# Normalize the series argument into a vector of (name, base code, suffix)
_z1_request(series::AbstractString) = _z1_request([series])
_z1_request(series::Symbol) = _z1_request(z1_curated_set(series))
_z1_request(series::Pair) = _z1_request([series])
function _z1_request(series::AbstractVector)
    isempty(series) && throw(ArgumentError("No Z.1 series requested"))
    out = Tuple{String, String, Union{Nothing, SubString{String}, String}}[]
    for s in series
        if s isa Pair
            base, suffix = _z1_parse_code(string(last(s)))
            push!(out, (string(first(s)), base, suffix))
        elseif s isa AbstractString
            base, suffix = _z1_parse_code(s)
            push!(out, ("", base, suffix))
        else
            throw(ArgumentError("Z.1 series must be codes (strings) or name => code pairs; got $(repr(s))"))
        end
    end
    return out
end

function _z1_frequency(request, frequency)
    suffixes = unique(filter(!isnothing, [r[3] for r in request]))
    length(suffixes) > 1 && throw(ArgumentError("One call reads one frequency, but the codes mix " *
        ".A and .Q. Read annual and quarterly series in separate calls."))
    from_suffix = isempty(suffixes) ? nothing : (only(suffixes) == "Q" ? :quarterly : :annual)
    if !isnothing(frequency)
        frequency in (:quarterly, :annual) || throw(ArgumentError(
            "frequency must be :quarterly or :annual; got :$frequency"))
        isnothing(from_suffix) || from_suffix === frequency || throw(ArgumentError(
            "frequency=:$frequency conflicts with the suffix .$(only(suffixes)) on the codes"))
        return frequency
    end
    return something(from_suffix, :quarterly)
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    import_Z1(z1::Z1Release, series; frequency=nothing, format=:long, date_range=nothing,
              allow_missing=false) -> DataFrame
    import_Z1(series; release=:current, dir=nothing, kwargs...) -> DataFrame

Import series from the Federal Reserve's Z.1 Financial Accounts (flow of funds), organized as a
tidy table with one row per series and period (`format=:long`) or one column per series
(`format=:wide`).

The first form reads from a release opened with [`z1_release`](@ref). The second opens the
release itself (the current one by default) and is convenient for a single import.

# Arguments
- `series`: what to import
  - a code, `"FL152090005"`, with or without the frequency suffix (`"FL152090005.Q"`)
  - a vector of codes
  - a vector of `name => code` pairs, which names the series: `[:net_worth => "FL152090005"]`
  - a curated set, by name: `:household_balance_sheet` (see [`z1_curated_sets`](@ref))
- `frequency`: `:quarterly` or `:annual`. One call reads one frequency. By default it comes from the
  codes' suffix, or is `:quarterly` when the codes have none.
- `format`: `:long` (default) or `:wide`
- `date_range`: `(Date, Date)`; keeps the periods whose last day falls in the range
- `allow_missing`: if `true`, codes that are not in the release are skipped with a warning
  instead of raising an error (useful for curated sets on older releases)
- `release`, `dir` (second form only): passed to [`z1_release`](@ref)

# Returns
- `format=:long`: a DataFrame with columns
  - `series::String`: the full code, with its suffix (`"FL152090005.Q"`)
  - `name::String`: the name given in a `name => code` pair, otherwise the full code
  - `dateq::QuarterlyDate` (quarterly) or `datey::Int` (annual)
  - `value::Union{Missing, Float64}`: as published (see Notes)
- `format=:wide`: `dateq` or `datey`, then one column per series, named by `name`, in the order
  requested, outer-joined on the period.

Table-level metadata records the source, release and reference quarter
(`DataFrames.metadata(df)`). Join [`z1_metadata`](@ref) on `series` for descriptions and units.

# Examples
```julia
z1 = z1_release()
import_Z1(z1, "FL152090005")                                   # household net worth
import_Z1(z1, [:net_worth => "FL152090005", :equities => "LM153064105"]; format=:wide)
import_Z1(z1, :household_balance_sheet; date_range=(Date(2000), Date(2024, 12, 31)))
import_Z1(z1, "FU103164105.A")                                 # annual flow
import_Z1("FL152090005")                                       # opens the current release
```

# Notes
- **Values are as published.** Most series are in millions of dollars, but some are percentages
  (e.g. `FL152090006`, net worth as a percent of disposable income). Flows with the `FA` prefix
  are seasonally adjusted annual rates; `FU` flows are quarterly amounts. Check the `unit`,
  `measure` and `units` columns of [`z1_metadata`](@ref).
- `ND` in the source becomes `missing`. Values such as -999 are real data, not missing codes.
- Quarterly data begin with fourth quarters only (1945 to 1951); every quarter from 1952.
- A series that appears in several tables is read from all of them; overlapping values must
  agree, and a disagreement raises an error.
- Codes change between releases. An unknown code raises an error; search the release with
  [`z1_search`](@ref) or see the Fed's list of code changes ($Z1_CHANGES_URL).
"""
function import_Z1(z1::Z1Release, series;
    frequency::Union{Nothing, Symbol}=nothing,
    format::Symbol=:long,
    date_range::Union{Nothing, Tuple{Date, Date}}=nothing,
    allow_missing::Bool=false)

    format in (:long, :wide) || throw(ArgumentError("format must be :long or :wide; got :$format"))
    if !isnothing(date_range) && date_range[1] > date_range[2]
        throw(ArgumentError("date_range starts after it ends: $(date_range)"))
    end

    request = _z1_request(series)
    freq = _z1_frequency(request, frequency)
    suffix = freq === :quarterly ? ".Q" : ".A"
    date_col = freq === :quarterly ? :dateq : :datey

    # resolve names and codes
    codes = [base * suffix for (_, base, _) in request]
    names_out = [isempty(n) ? c : n for ((n, _, _), c) in zip(request, codes)]
    available = Set(z1.dictionary.series)
    keep = [c in available for c in codes]
    if !all(keep)
        absent = unique(codes[.!keep])
        allow_missing || throw(ArgumentError(join(_z1_missing_code_message.(Ref(z1), absent), "\n")))
        @warn "Skipped Z.1 series not in this release ($z1), with allow_missing=true: " *
            join(absent, ", ") * ". Codes change between releases; see $Z1_CHANGES_URL"
    end
    codes = codes[keep]; names_out = names_out[keep]
    isempty(codes) && throw(ArgumentError("None of the requested Z.1 series are in this release"))

    allunique(names_out) || throw(ArgumentError("Series names must be unique; got " *
        join(unique(filter(n -> count(==(n), names_out) > 1, names_out)), ", ")))
    format === :wide && String(date_col) in names_out && throw(ArgumentError(
        "\"$date_col\" is the date column; choose another series name"))

    # read each series (once, even if requested twice)
    data = Dict(code => _z1_series_values(z1, code, freq, date_range) for code in unique(codes))
    P = freq === :quarterly ? QuarterlyDate : Int

    df = if format === :long
        DataFrame(:series => reduce(vcat, [fill(c, length(data[c].periods)) for c in codes]),
                  :name => reduce(vcat, [fill(n, length(data[c].periods)) for (c, n) in zip(codes, names_out)]),
                  date_col => reduce(vcat, [data[c].periods for c in codes]; init=P[]),
                  :value => reduce(vcat, [data[c].values for c in codes]; init=Union{Missing, Float64}[]))
    else
        periods = sort!(unique(reduce(vcat, [data[c].periods for c in codes]; init=P[])))
        wide = DataFrame(date_col => periods)
        for (c, n) in zip(codes, names_out)
            lookup = Dict(zip(data[c].periods, data[c].values))
            wide[!, n] = Union{Missing, Float64}[get(lookup, p, missing) for p in periods]
        end
        wide
    end

    _z1_annotate!(df, z1)
    return df
end

function import_Z1(series; release::Union{Symbol, Date, AbstractString}=:current,
    dir::Union{Nothing, AbstractString}=nothing, kwargs...)
    return import_Z1(z1_release(release; dir=dir), series; kwargs...)
end


# All observations of one series, combined across the tables it appears in, sorted by period
function _z1_series_values(z1::Z1Release, code::String, freq::Symbol, date_range)
    rows = findall(==(code), z1.dictionary.series)
    combined = Dict{String, Union{Missing, Float64}}()
    source = Dict{String, String}()
    for r in rows
        tname = z1.dictionary.table[r]
        t = _z1_table(z1, tname)
        col = t.values[z1.dictionary.column[r] - 1]
        here = "$tname ($(z1.dictionary.location[r]))"
        for (p, v) in zip(t.periods, col)
            if !haskey(combined, p) || ismissing(combined[p])
                combined[p] = v
                ismissing(v) || (source[p] = here)
            elseif !ismissing(v) && v != combined[p]
                throw(ErrorException("Z.1 series $code disagrees across tables for $p: " *
                    "$(combined[p]) in $(source[p]), $v in $here"))
            end
        end
    end
    periods = [_z1_period(p, freq) for p in keys(combined)]
    values = Union{Missing, Float64}[combined[p] for p in keys(combined)]
    order = sortperm(periods)
    periods, values = periods[order], values[order]
    if !isnothing(date_range)
        inrange = [date_range[1] <= _z1_period_end(p) <= date_range[2] for p in periods]
        periods, values = periods[inrange], values[inrange]
    end
    return (periods=periods, values=values)
end


function _z1_missing_code_message(z1::Z1Release, code::String)
    base, suffix = code[1:end-2], code[end]
    other = base * (suffix == 'Q' ? ".A" : ".Q")
    if other in Set(z1.dictionary.series)
        have = suffix == 'Q' ? "annual" : "quarterly"
        return "Z.1 series $code is not in this release, but $other is: it is published at " *
            "$have frequency only."
    end
    return "Z.1 series $code is not in this release ($z1). Codes change between releases: " *
        "search with z1_search(z1, \"...\"), or see the Fed's list of code changes at $Z1_CHANGES_URL."
end


function _z1_annotate!(df::DataFrame, z1::Z1Release)
    metadata!(df, "source", z1.source; style=:note)
    metadata!(df, "release", z1.release isa Date ? string(z1.release) :
        z1.release === :current ? "current" : "local file"; style=:note)
    isnothing(z1.reference_quarter) ||
        metadata!(df, "reference_quarter", string(z1.reference_quarter); style=:note)
    isnothing(z1.saved_path) || metadata!(df, "saved_path", z1.saved_path; style=:note)
    return df
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    z1_metadata(z1::Z1Release) -> DataFrame

Describe every series in a Z.1 release: one row per series code.

# Returns
A DataFrame with columns
- `series`: the full code (`"FL152090005.Q"`)
- `prefix`: the two letters (`"FL"`); see the Notes
- `sector_code`: digits 1–2 (`"15"`: households and nonprofit organizations)
- `instrument_code`: digits 3–7 (`"20900"`)
- `frequency`: `:quarterly` or `:annual`
- `description`: as published (`"Households and nonprofit organizations; net worth"`)
- `units`: the unit string as published
- `unit`, `scale`, `measure`, `seasonally_adjusted`, `annual_rate`: the unit string decoded;
  multiply a value by `scale` to get dollars (or percent)
- `tables`: the tables (and line) the series appears in, e.g. `["S1M_b (Line 42)"]`

# Notes
Prefixes: `FL` level (amount outstanding), `LM` level at market value, `LA` level seasonally
adjusted, `FU` transactions (not seasonally adjusted), `FA` transactions at a seasonally adjusted
annual rate, `FR` revaluations, `FV` other changes in volume, `FC` change in level, `FG` growth
rate, `PC` percent change. The unit columns come from the published unit string, which is the
authority: a few `FL` series are percentages.

The text `description` is published by the Fed; the code columns are read from the code itself.

# Examples
```julia
z1 = z1_release()
meta = z1_metadata(z1)
subset(meta, :sector_code => ByRow(==("66")))      # security brokers and dealers
```
"""
function z1_metadata(z1::Z1Release)
    d = z1.dictionary
    groups = Dict{String, Vector{Int}}()
    order = String[]
    for (i, s) in enumerate(d.series)
        haskey(groups, s) || push!(order, s)
        push!(get!(groups, s, Int[]), i)
    end
    unknown = Set{String}()
    rows = map(order) do s
        idx = groups[s]
        i = first(idx)
        raw = d.units[i]
        u = get(Z1_UNITS, lowercase(strip(raw)), nothing)
        isnothing(u) && push!(unknown, raw)
        u = something(u, (missing, missing, missing, missing, missing))
        (series = s, prefix = s[1:2], sector_code = s[3:4], instrument_code = s[5:9],
         frequency = s[end] == 'Q' ? :quarterly : :annual,
         description = d.description[i], units = raw,
         unit = u[1], scale = u[2], measure = u[3], seasonally_adjusted = u[4], annual_rate = u[5],
         tables = ["$(d.table[j]) ($(d.location[j]))" for j in idx])
    end
    isempty(unknown) || @warn "Unrecognized Z.1 unit strings (unit columns left missing): " *
        join(sort!(collect(unknown)), "; ")
    df = DataFrame(rows)
    _z1_annotate!(df, z1)
    return df
end


"""
    z1_search(z1::Z1Release, pattern; prefix=nothing, frequency=nothing) -> DataFrame

Find Z.1 series whose description or code matches `pattern`.

# Arguments
- `pattern`: a `String` (case-insensitive substring) or a `Regex`
- `prefix`: keep one prefix, e.g. `"LM"` (market value levels) or `"FA"`
- `frequency`: `:quarterly` or `:annual`

# Returns
- The rows of [`z1_metadata`](@ref) that match.

# Examples
```julia
z1 = z1_release()
z1_search(z1, "corporate equities"; prefix="LM")
z1_search(z1, r"brokers and dealers; total (financial assets|liabilities)"i)
```
"""
function z1_search(z1::Z1Release, pattern::Union{AbstractString, Regex};
    prefix::Union{Nothing, AbstractString, Symbol}=nothing,
    frequency::Union{Nothing, Symbol}=nothing)

    meta = z1_metadata(z1)
    hit = if pattern isa Regex
        [occursin(pattern, d) || occursin(pattern, s) for (d, s) in zip(meta.description, meta.series)]
    else
        p = lowercase(pattern)
        [occursin(p, lowercase(d)) || occursin(p, lowercase(s)) for (d, s) in zip(meta.description, meta.series)]
    end
    isnothing(prefix) || (hit .&= meta.prefix .== uppercase(string(prefix)))
    isnothing(frequency) || (hit .&= meta.frequency .== frequency)
    return meta[hit, :]
end
# --------------------------------------------------------------------------------------------------
