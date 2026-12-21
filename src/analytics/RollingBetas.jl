# --------------------------------------------------------------------------------------------------
# RollingBetas.jl (was betas.jl)

# estimating regressions on financial data ...


# List of exported functions
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    calculate_rolling_betas(X, y; window=60, min_data=nothing, method=:linalg)

Rolling OLS of `y` on the columns of `X` (include a column of ones for an intercept).

Row `i` of the result holds the coefficients estimated on rows `i-window+1:i`, using only rows
where `y` and every column of `X` are finite and non-missing. Rows before `window`, and windows with fewer
than `min_data` complete rows (default and minimum: the number of regressors), are `missing`.

# Methods
- `:linalg` (default): updates `X'X` and `X'y` as the window moves (add the entering row,
  subtract the leaving row) and solves the normal equations with a Cholesky factorization.
  The sums are rebuilt from scratch every `window` steps to stop rounding drift. A window whose
  regressors are collinear or nearly so (reciprocal condition number of the column-scaled `X'X`
  below `1e-6`) uses column-pivoted QR. Rank-deficient windows have no unique
  coefficients and are left `missing`.
- `:lm`: fits least squares on every window from scratch (column-pivoted QR). Much slower; kept
  as a reference implementation. Rank-deficient windows are `missing`, as with `:linalg`.

# Example
```julia
β = calculate_rolling_betas([ones(nrow(df)) df.mktrf], df.ret_excess; window=60, min_data=36)
```
"""
function calculate_rolling_betas(X, y;
    window=60, min_data=nothing,
    method = :linalg)

    n, p = size(X)
    length(y) == n || throw(DimensionMismatch("X has $n rows but y has $(length(y)) elements"))
    window >= 1 || throw(ArgumentError("window must be positive, got $window"))
    _min_data = something(min_data, p)
    _min_data >= p || throw(ArgumentError(
        "min_data must be at least the number of regressors ($p), got $_min_data"))

    res = Array{Union{Missing, Float64}}(missing, (n,p))

    if method == :linalg
        p == 0 && return res
        _rolling_betas_normal_equations!(res, X, y, window, _min_data)
    elseif method == :lm
        valid = _complete_rows(X, y)
        for i in window:n
            X_window = @view X[i-window+1:i, :]
            y_window = @view y[i-window+1:i]
            non_missing = @view valid[i-window+1:i]
            count(non_missing) < _min_data && continue

            b = _qr_fit(Matrix{Float64}(X_window[non_missing, :]), Vector{Float64}(y_window[non_missing]))
            isnothing(b) || (res[i, :] = b)
        end
    else
       throw(ArgumentError("method must be one of: :linalg, :lm"))
    end

    return res
end


# rows where y and every regressor are present
function _complete_rows(X, y)
    n, p = size(X)
    valid = falses(n)
    @inbounds for t in 1:n
        _finite_value(y[t]) || continue
        ok = true
        for j in 1:p
            if !_finite_value(X[t, j])
                ok = false
                break
            end
        end
        valid[t] = ok
    end
    return valid
end

# add (sign = 1) or remove (sign = -1) row t from the upper triangle of X'X and from X'y
@inline function _update_normal_equations!(XtX, Xty, X, y, t, sign)
    p = length(Xty)
    rebuild = false
    @inbounds for j in 1:p
        xj = sign * Float64(X[t, j])
        xy = xj * Float64(y[t])
        Xty[j] += xy
        for k in 1:j
            XtX[k, j] += xj * Float64(X[t, k])
        end
        # Removing a dominant observation can erase the small terms that remain.
        # The condition number of the resulting matrix cannot detect this loss.
        if sign < 0
            rebuild |= XtX[j, j] < 1e-6 * xj^2 || abs(Xty[j]) < 1e-6 * abs(xy)
        end
    end
    return rebuild
end

function _rebuild_normal_equations!(XtX, Xty, X, y, valid, rows)
    fill!(XtX, 0.0)
    fill!(Xty, 0.0)
    for t in rows
        valid[t] && _update_normal_equations!(XtX, Xty, X, y, t, 1.0)
    end
    return nothing
end

# Solve X'X β = X'y by Cholesky after scaling X'X to unit diagonal (scaling does not change
# β but makes the condition number measure collinearity rather than units). Returns false, so
# the caller falls back to QR, when the scaled X'X is singular or its reciprocal condition
# number is below RCOND_MIN: the normal equations then lose too much precision relative to QR.
const RCOND_MIN = 1e-6

function _solve_equilibrated!(b, A, Ainv, d, XtX, Xty)
    p = length(b)
    @inbounds for j in 1:p
        XtX[j, j] > 0 || return false
        d[j] = 1 / sqrt(XtX[j, j])
    end
    @inbounds for j in 1:p, i in 1:j
        A[i, j] = d[i] * XtX[i, j] * d[j]
    end
    norm1 = 0.0                       # 1-norm of the scaled symmetric matrix
    @inbounds for j in 1:p
        s = 0.0
        for i in 1:p
            s += abs(i <= j ? A[i, j] : A[j, i])
        end
        norm1 = max(norm1, s)
    end
    F = cholesky!(Symmetric(A, :U); check=false)
    issuccess(F) || return false
    copyto!(Ainv, I)                  # explicit inverse: p is small
    ldiv!(F, Ainv)
    1 / (norm1 * opnorm(Ainv, 1)) >= RCOND_MIN || return false
    @inbounds for j in 1:p
        b[j] = d[j] * Xty[j]
    end
    ldiv!(F, b)
    b .*= d
    return true
end

function _rolling_betas_normal_equations!(res, X, y, window, min_data)
    n, p = size(X)
    valid = _complete_rows(X, y)

    XtX  = zeros(p, p)   # running sums (upper triangle)
    Xty  = zeros(p)
    A    = zeros(p, p)   # equilibrated X'X, factorized in place
    Ainv = zeros(p, p)
    b    = zeros(p)
    d    = zeros(p)      # column scaling 1/sqrt(diag(X'X))

    n_valid = 0
    steps_since_rebuild = 0
    for t in 1:n
        if valid[t]
            _update_normal_equations!(XtX, Xty, X, y, t, 1.0)
            n_valid += 1
        end
        rebuild = false
        if t > window && valid[t - window]
            rebuild = _update_normal_equations!(XtX, Xty, X, y, t - window, -1.0)
            n_valid -= 1
        end
        t < window && continue

        steps_since_rebuild += 1
        if rebuild || steps_since_rebuild >= window
            _rebuild_normal_equations!(XtX, Xty, X, y, valid, t-window+1:t)
            steps_since_rebuild = 0
        end
        n_valid < min_data && continue

        _solve_equilibrated!(b, A, Ainv, d, XtX, Xty) && (res[t, :] .= b; continue)

        # singular or badly conditioned window: QR on the window itself
        rows = (t-window+1:t)[view(valid, t-window+1:t)]
        b_qr = _qr_fit(Matrix{Float64}(X[rows, :]), Vector{Float64}(y[rows]))
        isnothing(b_qr) || (res[t, :] .= b_qr)
    end
    return res
end

# Least squares by column-pivoted QR; `nothing` when X is rank deficient (no unique coefficients)
function _qr_fit(X::Matrix{Float64}, y::Vector{Float64})
    F = qr(X, ColumnNorm())
    R = F.R
    tol = max(size(X)...) * eps(Float64) * abs(R[1, 1])
    any(j -> abs(R[j, j]) <= tol, 1:size(X, 2)) && return nothing
    return F \ y
end
# --------------------------------------------------------------------------------------------------
