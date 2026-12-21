# Download.jl

# Shared download helpers for the public data sources (Z.1 now; Fama-French and GSW to follow).
# Contract: fetch to a temporary file, check it, then move it into place; never leave partial
# files behind; keep the cause of a failure.
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    _fetch(url; path=nothing, refresh=false, timeout=120, check=nothing) -> String

Download `url` and return the path of the local copy.

- `path=nothing`: download to a temporary file (the caller removes it).
- `path` set: keep the download there. An existing file is reused unless `refresh=true`.
- `check`: optional function called on the downloaded file before it is moved into place; it
  should throw if the file is not what was expected (an HTML error page, a truncated zip).

The download goes to a temporary file first, so an interrupted download never leaves a partial
file at `path`. A failed request is rethrown with the URL in the message and the original error
as its cause.
"""
function _fetch(url::AbstractString; path::Union{Nothing,AbstractString}=nothing,
    refresh::Bool=false, timeout::Real=120, check=nothing)

    if !isnothing(path) && isfile(path) && !refresh
        return String(path)
    end

    tmp = tempname()
    try
        Downloads.download(url, tmp; timeout=timeout)
        isnothing(check) || check(tmp)
    catch e
        rm(tmp; force=true)
        if e isa Downloads.RequestError
            throw(ErrorException("Download failed: $url\n  cause: $(sprint(showerror, e))"))
        end
        rethrow()
    end

    isnothing(path) && return tmp
    mkpath(dirname(abspath(path)))
    mv(tmp, path; force=true)
    return String(path)
end


"""
    _with_zip(f, path)

Open the zip archive at `path`, call `f(reader)`, and always close the archive.
"""
function _with_zip(f, path::AbstractString)
    reader = ZipFile.Reader(path)
    try
        return f(reader)
    finally
        close(reader)
    end
end


"""
    _check_zip(required_dirs) -> Function

Return a check for `_fetch` that requires a readable zip archive containing entries under each
of `required_dirs` (e.g. `["csv/", "data_dictionary/"]`). Servers sometimes answer a missing
file with an HTML page and status 200; this catches it.
"""
function _check_zip(required_dirs::Vector{String})
    return function (file)
        names = try
            _with_zip(r -> [f.name for f in r.files], file)
        catch
            head = open(io -> String(read(io, min(filesize(file), 200))), file)
            throw(ErrorException("Downloaded file is not a zip archive " *
                "(it starts with $(repr(first(head, 60))))"))
        end
        for d in required_dirs
            any(startswith(d), names) ||
                throw(ErrorException("Downloaded zip has no entries under \"$d\""))
        end
        return nothing
    end
end
# --------------------------------------------------------------------------------------------------
