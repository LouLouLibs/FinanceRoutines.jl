# --------------------------------------------------------------------------------------------------

# ImportFamaFrench.jl

# Collection of functions that import
#  financial data from Ken French's website into julia
# --------------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
# Shared helper: the text of the CSV inside a Ken French zip, downloaded or read from `path`
# --------------------------------------------------------------------------------------------------
function _ff_csv_text(url::AbstractString, path::Union{Nothing, AbstractString})
    if !isnothing(path)
        isfile(path) || throw(ArgumentError("No file at \"$path\""))
        return _ff_csv_in_zip(path)
    end
    file = _fetch(url)
    try
        return _ff_csv_in_zip(file)
    finally
        rm(file; force=true)
    end
end

function _ff_csv_in_zip(file::AbstractString)
    return _with_zip(file) do reader
        entries = filter(f -> endswith(lowercase(f.name), ".csv"), reader.files)
        isempty(entries) && throw(ErrorException("No CSV file inside the zip $file"))
        read(first(entries), String)
    end
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    import_FF3(; frequency::Symbol=:monthly, path=nothing) -> DataFrame

Import Fama-French 3-factor model data directly from Ken French's data library.

Downloads and parses the Fama-French research data factors (market risk premium,
size factor, value factor, and risk-free rate) at the specified frequency.

# Arguments
- `frequency::Symbol=:monthly`: Data frequency to import. Options are:
  - `:monthly` - Monthly factor returns (default)
  - `:annual` - Annual factor returns
  - `:daily` - Daily factor returns
- `path`: a zip already downloaded from the data library (the file matching `frequency`: the
  daily zip for `:daily`, the other one for `:monthly` and `:annual`); read instead of downloading

# Returns
- `DataFrame`: Fama-French 3-factor data with columns:
  - **Monthly/Annual**: `datem` (`MonthlyDate`) / `datey` (`Int`), `mktrf`, `smb`, `hml`, `rf`
  - **Daily**: `date`, `mktrf`, `smb`, `hml`, `rf`

Where:
- `mktrf`: Market return minus risk-free rate (market risk premium)
- `smb`: Small minus big (size factor)
- `hml`: High minus low (value factor)
- `rf`: Risk-free rate

# Examples
```julia
# Import monthly data (default)
monthly_ff = import_FF3()

# Import annual data
annual_ff = import_FF3(frequency=:annual)

# Import daily data
daily_ff = import_FF3(frequency=:daily)
```

# Notes
- Data is sourced directly from Kenneth French's data library at Dartmouth
- Monthly and annual data excludes the daily/monthly breakdowns respectively
- Date formats are automatically parsed to appropriate Julia date types
- Source codes -99.99 and -999 become missing. Daily rows without the first factor are dropped
- Downloads from the data library unless `path` is given, which works offline
- Factor returns are in **percent**, as published (`0.53` means 0.53%). CRSP returns are
  decimals: divide by 100 before combining them

# Data Source
Kenneth R. French Data Library: https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/data_library.html
"""
function import_FF3(; frequency::Symbol=:monthly, path::Union{Nothing, AbstractString}=nothing)
    url_mth_yr = "https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/ftp/F-F_Research_Data_Factors_CSV.zip"
    url_daily  = "https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/ftp/F-F_Research_Data_Factors_daily_CSV.zip"
    col_types  = [String7, Float64, Float64, Float64, Float64]

    return _import_ff_factors(frequency, url_mth_yr, url_daily, col_types; path=path,
        col_names_monthly = [:datem, :mktrf, :smb, :hml, :rf],
        col_names_annual  = [:datey, :mktrf, :smb, :hml, :rf],
        col_names_daily   = [:date, :mktrf, :smb, :hml, :rf])
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# Shared import logic for FF3/FF5/momentum — handles all three frequencies
# --------------------------------------------------------------------------------------------------
function _import_ff_factors(frequency::Symbol, url_mth_yr, url_daily, col_types;
    col_names_monthly, col_names_annual, col_names_daily, path=nothing)

    frequency in (:annual, :monthly, :daily) || throw(ArgumentError(
        "Frequency $frequency not known. Options are :daily, :monthly, or :annual"))

    if frequency == :annual

        csv_text = _ff_csv_text(url_mth_yr, path)
        df = _parse_ff_annual(IOBuffer(csv_text), types=col_types, col_names=col_names_annual)
        # the year arrives as a padded string ("  1927"); return it as an Int
        transform!(df, col_names_annual[1] => ByRow(x -> parse(Int, strip(x))) => col_names_annual[1])
        return df

    elseif frequency == :monthly

        csv_text = _ff_csv_text(url_mth_yr, path)
        df = _parse_ff_monthly(IOBuffer(csv_text), types=col_types, col_names=col_names_monthly)
        transform!(df, col_names_monthly[1] => ByRow(x -> MonthlyDate(x, "yyyymm")) => col_names_monthly[1])
        return df

    elseif frequency == :daily

        csv_text = _ff_csv_text(url_daily, path)
        df = _parse_ff_daily(IOBuffer(csv_text), col_names=col_names_daily)
        date_col = col_names_daily[1]
        val_col = col_names_daily[2]
        subset!(df, date_col => ByRow(!ismissing), val_col => ByRow(!ismissing))
        transform!(df, :date => ByRow(x -> Date(string(x), "yyyymmdd")) => :date)
        return df
    end
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# French's published numeric missing codes occur in padded fields at every frequency.
function _ff_table(buffer, col_names; types=nothing)
    df = DataFrame(CSV.File(buffer; header=false, delim=",", ntasks=1, types=types))
    rename!(df, col_names)
    for col in col_names[2:end]
        values = df[!, col]
        if any(x -> !ismissing(x) && x in (-99.99, -999), values)
            df[!, col] = replace(values, -99.99 => missing, -999 => missing)
        end
    end
    return df
end

function _parse_ff_annual(zip_file; types=nothing,
    col_names=[:datey, :mktrf, :smb, :hml, :rf])

    lines = String[]
    found_annual = false

    # Read all lines from the zip file entry
    file_lines = split(String(read(zip_file)), '\n')

    for line in file_lines
        if occursin(r"Annual Factors", line)
            found_annual = true
            continue
        end

        if found_annual
            # Data lines start with a 4-digit year
            if occursin(r"^\s*\d{4}", line)
                clean_line = replace(line, r"[\r]" => "")
                push!(lines, clean_line)
            elseif !isempty(lines) && occursin(r"^\s*$", line)
                # Empty line after we've started collecting data = end of section
                break
            end
            # Otherwise skip (headers, sub-headers, blank lines before data)
        end
    end

    if !found_annual
        error("Annual Factors section not found in file")
    end

    lines_buffer = IOBuffer(join(lines, "\n"))
    return _ff_table(lines_buffer, col_names; types=types)
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# Daily files are a free-text preamble (its length and blank lines change between releases), one
# header row, rows that start with a yyyymmdd date, and a copyright footer. Keeping only the dated
# rows does not depend on the preamble or footer layout.
function _parse_ff_daily(zip_file; col_names)

    file_lines = split(String(read(zip_file)), '\n')
    data_lines = [replace(line, r"[\r]" => "") for line in file_lines if occursin(r"^\s*\d{8}\s*,", line)]
    isempty(data_lines) && error("No daily data rows found in file")

    buffer = IOBuffer(join(data_lines, "\n"))
    return _ff_table(buffer, col_names)
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
function _parse_ff_monthly(zip_file; types=nothing,
    col_names=[:datem, :mktrf, :smb, :hml, :rf])

    # Read all lines from the zip file entry
    file_lines = split(String(read(zip_file)), '\n')

    # Find the first data line (starts with digits, like "192607")
    skipto = 1
    for (i, line) in enumerate(file_lines)
        if occursin(r"^\s*\d{6}", line)
            skipto = i
            break
        end
    end

    # Collect data lines until we hit "Annual Factors"
    data_lines = String[]

    for i in skipto:length(file_lines)
        line = file_lines[i]

        # Stop when we hit Annual Factors section
        if occursin(r"Annual Factors", line)
            break
        end

        # Skip empty lines
        if occursin(r"^\s*$", line)
            continue
        end

        # Add non-empty data lines
        push!(data_lines, line)
    end

    # Create IOBuffer with header + data
    buffer = IOBuffer(join(data_lines, "\n"))

    return _ff_table(buffer, col_names; types=types)

end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    import_FF5(; frequency::Symbol=:monthly, path=nothing) -> DataFrame

Import Fama-French 5-factor model data directly from Ken French's data library.

Downloads and parses the Fama-French 5-factor research data (market risk premium,
size, value, profitability, and investment factors plus the risk-free rate).

# Arguments
- `frequency::Symbol=:monthly`: Data frequency. Options: `:monthly`, `:annual`, `:daily`
- `path`: a zip already downloaded from the data library, matching `frequency`; read instead of
  downloading

# Returns
- `DataFrame` with columns:
  - **Monthly**: `datem`, `mktrf`, `smb`, `hml`, `rmw`, `cma`, `rf`
  - **Annual**: `datey`, `mktrf`, `smb`, `hml`, `rmw`, `cma`, `rf`
  - **Daily**: `date`, `mktrf`, `smb`, `hml`, `rmw`, `cma`, `rf`

Where:
- `mktrf`: Market return minus risk-free rate
- `smb`: Small minus big (size)
- `hml`: High minus low (value)
- `rmw`: Robust minus weak (profitability)
- `cma`: Conservative minus aggressive (investment)
- `rf`: Risk-free rate

Factor returns are in **percent**, as published (`0.53` means 0.53%); annual `datey` is an `Int`.

# Examples
```julia
monthly_ff5 = import_FF5()
annual_ff5 = import_FF5(frequency=:annual)
daily_ff5 = import_FF5(frequency=:daily)
```

# Data Source
Kenneth R. French Data Library: https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/data_library.html
"""
function import_FF5(; frequency::Symbol=:monthly, path::Union{Nothing, AbstractString}=nothing)
    url_mth_yr = "https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/ftp/F-F_Research_Data_5_Factors_2x3_CSV.zip"
    url_daily  = "https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/ftp/F-F_Research_Data_5_Factors_2x3_daily_CSV.zip"
    col_types  = [String7, Float64, Float64, Float64, Float64, Float64, Float64]

    return _import_ff_factors(frequency, url_mth_yr, url_daily, col_types; path=path,
        col_names_monthly = [:datem, :mktrf, :smb, :hml, :rmw, :cma, :rf],
        col_names_annual  = [:datey, :mktrf, :smb, :hml, :rmw, :cma, :rf],
        col_names_daily   = [:date, :mktrf, :smb, :hml, :rmw, :cma, :rf])
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    import_FF_momentum(; frequency::Symbol=:monthly, path=nothing) -> DataFrame

Import Fama-French momentum factor from Ken French's data library.

# Arguments
- `frequency::Symbol=:monthly`: Data frequency. Options: `:monthly`, `:annual`, `:daily`
- `path`: a zip already downloaded from the data library, matching `frequency`; read instead of
  downloading

# Returns
- `DataFrame` with columns:
  - **Monthly**: `datem`, `mom`
  - **Annual**: `datey`, `mom`
  - **Daily**: `date`, `mom`

`mom` is in **percent**, as published; annual `datey` is an `Int`.

# Examples
```julia
monthly_mom = import_FF_momentum()
daily_mom = import_FF_momentum(frequency=:daily)
```

# Data Source
Kenneth R. French Data Library: https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/data_library.html
"""
function import_FF_momentum(; frequency::Symbol=:monthly, path::Union{Nothing, AbstractString}=nothing)
    url_mth_yr = "https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/ftp/F-F_Momentum_Factor_CSV.zip"
    url_daily  = "https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/ftp/F-F_Momentum_Factor_daily_CSV.zip"
    col_types  = [String7, Float64]

    return _import_ff_factors(frequency, url_mth_yr, url_daily, col_types; path=path,
        col_names_monthly = [:datem, :mom],
        col_names_annual  = [:datey, :mom],
        col_names_daily   = [:date, :mom])
end
# --------------------------------------------------------------------------------------------------
