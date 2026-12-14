@testset verbose=true "betas tests ... " begin

    import Dates: Date, Month
    import Statistics: mean


# -- generate a test dataframe
    function gen_dataset(; 
        return_noise = 0.0,
        missing_ratio = 0.0
        )

        dates = [ 
            Date(2010,1,1):Month(1):Date(2022,12,31),
            Date(2017,1,1):Month(1):Date(2024,12,31),
            Date(2000,1,1):Month(1):Date(2015,12,31)
            ]
        n = length(dates)
        firms = [1, 2, 3]
        α = [0, 0.1, 0.05]
        β = [0.8 1 1.2; 0.2 -0.3 0; -0.8 0.1 0]

        # generate aggregate factors
        date_factors = minimum(minimum.(dates)):Month(1):maximum(maximum.(dates))
        df_factors = DataFrame(
            datem = date_factors,
            mkt = accumulate((x,ϵ) -> 0.9*x + 0.1 * ϵ, randn(length(date_factors))),
            F1  = accumulate((x,ϵ) -> 0.5*x + 0.5 * ϵ, randn(length(date_factors))), 
            F2  = accumulate((x,ϵ) -> 0.05*x + 0.9 * ϵ, randn(length(date_factors)))
            )
        
        df_firms = [
            leftjoin(
                DataFrame(
                    datem = dates[i], firm_id = firms[i], 
                    α = α[i], βmkt = β[1, i], βF1 = β[2, i], βF2 = β[3, i]),
                df_factors, on = :datem)
            for i in 1:3]
        df_firms = reduce(vcat, df_firms)
        
        # -- estimate the return with some noise
        # @transform!(df_firms, 
        #     :ret = :α + :βmkt .* :mkt + :βF1 .* :F1 + :βF2 .* :F2 + 0.0.*randn(nrow(df_firms)) )
        transform!(df_firms,
            AsTable([:α, :βmkt, :mkt, :βF1, :F1, :βF2, :F2]) => 
            (n -> n.α + n.βmkt .* n.mkt + n.βF1 .* n.F1 + n.βF2 .* n.F2 + 0.0.*randn(nrow(df_firms))) => 
            :ret)
        allowmissing!(df_firms, :ret)

        # put some random missing ...     
        df_firms[rand(1:nrow(df_factors), round(Int, missing_ratio*nrow(df_factors))), :ret] .= missing;
        sort!(df_firms, [:firm_id, :datem])

        return df_firms
    end


# -- test the function when we have fixed betas ... but we are running rolling regressions
    df_firms = gen_dataset()
    insertcols!(df_firms, :a => missing, :bmkt => missing, :bF1 => missing, :bF2 => missing)

    for subdf in groupby(df_firms, :firm_id)
        β = calculate_rolling_betas(
            [ones(nrow(subdf)) subdf.mkt subdf.F1 subdf.F2],
            subdf.ret; 
            window=60, min_data=nothing
        )
        # Create and assign columns for β coefficients
        subdf[!, [:a, :bmkt, :bF1, :bF2]] = β
    end
    
    df_test1 = @p df_firms |>
        subset(__, :a => ByRow(x -> !ismissing(x))) |>
        select(__, :datem, :firm_id, 
            [:a, :α]       => ByRow((x,y) -> x - y) => :Δ_a, 
            [:bmkt, :βmkt] => ByRow((x,y) -> x - y) => :Δ_bmkt, 
            [:bF1, :βF1]   => ByRow((x,y) -> x - y) => :Δ_bF1, 
            [:bF2, :βF2]   => ByRow((x,y) -> x - y) => :Δ_bF2) |> 
        groupby(__, :firm_id) |>
        combine(__, [:Δ_a, :Δ_bmkt, :Δ_bF1, :Δ_bF2] .=> mean, renamecols=false)
    
    @test isapprox.(0.0,
        maximum(abs.(Array(combine(df_test1, [:Δ_a, :Δ_bmkt, :Δ_bF1, :Δ_bF2] .=> mean)[1, :]))),
        atol = 1E-10)


# -- :linalg and :lm agree when inputs carry missing values (Union{Missing,Float64} eltypes)
    X_m = Matrix{Union{Missing, Float64}}([ones(120) randn(120, 2)])
    y_m = Vector{Union{Missing, Float64}}(X_m * [0.1, 0.8, -0.3] .+ 0.01 .* randn(120))
    y_m[[5, 40, 77]] .= missing
    X_m[[12, 90], 2] .= missing
    β_linalg = calculate_rolling_betas(X_m, y_m; window=60, method=:linalg)
    β_lm     = calculate_rolling_betas(X_m, y_m; window=60, method=:lm)
    @test count(!ismissing, β_linalg) == 61 * 3
    @test all(isapprox.(skipmissing(β_linalg), skipmissing(β_lm), atol=1E-10))


# -- incremental :linalg matches a per-window QR fit (issue #53)
    import LinearAlgebra: qr
    function betas_per_window_qr(X, y; window=60, min_data=size(X, 2))
        n, p = size(X)
        res = Array{Union{Missing, Float64}}(missing, (n, p))
        for i in window:n
            rows = [t for t in i-window+1:i if !ismissing(y[t]) && !any(ismissing, X[t, :])]
            length(rows) < min_data && continue
            res[i, :] = qr(Matrix{Float64}(X[rows, :])) \ Vector{Float64}(y[rows])
        end
        return res
    end
    max_abs_diff(a, b) = maximum(abs.(coalesce.(a, 0.0) .- coalesce.(b, 0.0)))
    # largest row-wise error relative to the size of the reference coefficients
    max_rel_diff(a, b) = maximum(
        maximum(abs.(a[i, :] .- b[i, :])) / maximum(abs.(b[i, :]))
        for i in axes(b, 1) if !any(ismissing, b[i, :]))

    # long series: many add/remove steps and periodic rebuilds of X'X
    n_long = 3_000
    X_long = Matrix{Union{Missing, Float64}}([ones(n_long) randn(n_long, 3)])
    y_long = Vector{Union{Missing, Float64}}(X_long * [0.01, 0.8, -0.3, 0.2] .+ 0.05 .* randn(n_long))
    y_long[1:7:end] .= missing
    X_long[3:11:end, 3] .= missing
    # 4-row windows with 4 regressors are exactly identified and can be badly conditioned
    # (cond(X) ~ 1e3): the normal equations then lose a few digits relative to QR
    for (w, md, rtol) in [(60, nothing, 1e-12), (60, 45, 1e-12), (24, 10, 1e-12), (4, 4, 1e-9)]
        β_new = calculate_rolling_betas(X_long, y_long; window=w, min_data=md)
        β_ref = betas_per_window_qr(X_long, y_long; window=w, min_data=something(md, 4))
        @test isequal(ismissing.(β_new), ismissing.(β_ref))
        @test max_rel_diff(β_new, β_ref) < rtol
    end

    # regressors on a large scale (e.g. returns in percent)
    X_pct = [ones(500) 100 .* randn(500, 2)]
    y_pct = X_pct * [0.5, 0.01, -0.02] .+ randn(500)
    @test max_abs_diff(calculate_rolling_betas(X_pct, y_pct), betas_per_window_qr(X_pct, y_pct)) < 1e-12

    # A duplicate factor leaves the coefficients unidentified until it diverges.
    x_c = randn(200)
    X_c = [ones(200) x_c [t <= 100 ? x_c[t] : randn() for t in 1:200]]
    y_c = X_c[:, 1:2] * [0.1, 0.5] .+ 0.01 .* randn(200)
    β_c = calculate_rolling_betas(X_c, y_c)
    @test all(ismissing, β_c[60:100, :])
    β_c_ref = betas_per_window_qr(X_c[101:end, :], y_c[101:end])
    @test max_abs_diff(β_c[160:end, :], β_c_ref[60:end, :]) < 1e-10

    β_zero = calculate_rolling_betas([ones(4) [0., 0., 0., 1.]], [1., 2., 3., 4.]; window=3)
    @test all(ismissing, β_zero[3, :])
    @test β_zero[4, :] ≈ [2.5, 1.5]
    β_scale = calculate_rolling_betas(reshape([1e8, 2., 1., 1.], :, 1), [0., 2., 1., 1.]; window=3)
    @test β_scale[end, 1] ≈ 1
    for bad in (NaN, Inf, 1e18)
        β = calculate_rolling_betas(ones(4, 1), [bad, 1., 1., 1.]; window=3)
        @test β[end, 1] ≈ 1
    end

    # windows with too few complete rows stay missing
    y_sparse = Vector{Union{Missing, Float64}}(y_pct)
    y_sparse[100:200] .= missing
    β_sparse = calculate_rolling_betas(X_pct, y_sparse; window=60, min_data=30)
    # window t-59:t keeps 159-t complete rows before row 100 and t-200 after row 200
    @test !any(ismissing, β_sparse[129, :])
    @test all(ismissing, β_sparse[130:229, :])
    @test !any(ismissing, β_sparse[230, :])

    @test_throws DimensionMismatch calculate_rolling_betas(X_pct, y_pct[1:end-1])
    @test_throws ArgumentError calculate_rolling_betas(X_pct, y_pct; method=:qr)
    @test_throws ArgumentError calculate_rolling_betas(X_pct, y_pct; min_data=2)


end









