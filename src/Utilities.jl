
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
"""
    _validate_date_range(date_range; earliest, latest) -> Tuple{Date, Date}

Validate and normalize a date range: the one rule for every `date_range` keyword in the package.
Swaps reversed dates with a warning; warns on a start before `earliest` (skip with `nothing`) and
an end after `latest`.
"""

function _validate_date_range(date_range::Tuple{Date, Date};
    earliest::Union{Nothing, Date}=Date("1925-01-01"),
    latest::Date=Dates.today() + Month(6))

    start_date, end_date = date_range
    if start_date > end_date
        @warn "Start date after end date, swapping" start_date end_date
        start_date, end_date = end_date, start_date
    end
    !isnothing(earliest) && start_date < earliest &&
        @warn "Start date $start_date is before earliest available data ($earliest)"
    end_date > latest && @warn "End date $end_date is in the future"
    return (start_date, end_date)
end
# --------------------------------------------------------------------------------------------------
