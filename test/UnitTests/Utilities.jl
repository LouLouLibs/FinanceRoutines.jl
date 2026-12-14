# --------------------------------------------------------------------------------------------------
# Utilities that don't need a WRDS connection
# --------------------------------------------------------------------------------------------------

@testset verbose=true "Utilities (no WRDS)" begin

    @testset "WRDS connection string survives special characters (issue #42)" begin
        # parse the connection string with libpq itself (no network) and read the values back
        parsed(conninfo) = Dict(o.keyword => o.val for o in FinanceRoutines.LibPQ.conninfo(conninfo))
        for (user, password) in [("alice", "plain"), ("alice", "it's"), ("alice", "back\\slash"),
                                 ("alice", "a'b\\c'\\"), ("alice", "with space = x"), ("o'neil", "pw")]
            opts = parsed(FinanceRoutines._wrds_conninfo(user, password))
            @test opts["user"] == user
            @test opts["password"] == password
            @test opts["host"] == "wrds-pgdata.wharton.upenn.edu"
            @test opts["port"] == "9737"
            @test opts["dbname"] == "wrds"
            @test opts["sslmode"] == "require"
        end
    end

end
