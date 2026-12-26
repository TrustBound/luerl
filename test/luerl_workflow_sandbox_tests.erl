%% Licensed under the Apache License, Version 2.0.
-module(luerl_workflow_sandbox_tests).
-include_lib("eunit/include/eunit.hrl").

removed_globals_test() ->
    State = luerl_sandbox:init_workflow(),
    Script = <<"return os, io, file, require, load, loadfile, loadstring, "
               "dofile, package, print, math.random, math.randomseed">>,
    {ok, Values, _} = luerl:do_dec(Script, State),
    ?assertEqual([nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,nil], Values).

unavailable_calls_test() ->
    State = luerl_sandbox:init_workflow(),
    Script = <<"local function denied(f) return not pcall(f) end "
               "return denied(function() os.time() end), "
               "denied(function() os.date() end), "
               "denied(function() os.clock() end), "
               "denied(function() math.random() end), "
               "denied(function() math.randomseed(1) end), "
               "denied(function() print('unexpected') end)">>,
    {ok, Values, _} = luerl:do_dec(Script, State),
    ?assertEqual([true,true,true,true,true,true], Values).

approved_host_test() ->
    State = luerl_sandbox:init_workflow(),
    {ok, Bound} = luerl:set_table_keys_dec([<<"approved_echo">>], fun echo/1, State),
    {ok, Values, _} = luerl:do_dec(<<"return approved_echo(math.abs(-7)), _G.os, _G.print">>, Bound),
    ?assertEqual([7,nil,nil], Values).

echo([Value]) -> [Value].

%% Exercise the combined runner, including the original string-limit fixture.
workflow_limits_test() ->
    State = luerl_sandbox:init_workflow(),
    Flags = #{max_string_size => 1024, max_time => 2000, max_reductions => 1000000000,
              reduction_interval => 4294967295},
    ?assertMatch({ok,[1024,nil,nil],_},
                 luerl_sandbox:run(<<"return #string.rep('ab',512),os,print">>, Flags, State)),
    ?assertMatch({lua_error,string_too_long,_},
                 luerl_sandbox:run(<<"return string.rep('x',1025)">>, Flags, State)),
    ?assertEqual({messages,[]}, process_info(self(), messages)).

owner_exit_test() ->
    Caller = self(),
    Tag = make_ref(),
    Block = fun(_,S) ->
        Caller ! {Tag,self()},
        receive release -> {[],S} end
    end,
    {ok,B} = luerl:set_table_keys_dec([<<"block">>],Block,luerl_sandbox:init_workflow()),
    {Owner,Ref} = spawn_monitor(fun() ->
        luerl_sandbox:run(<<"block()">>,#{max_time=>2000},B)
    end),
    receive {Tag,Worker} ->
        Watch = monitor(process,Worker),
        exit(Owner,kill),
        receive {'DOWN',Ref,process,Owner,killed} -> ok end,
        receive {'DOWN',Watch,process,Worker,killed} -> ok end
    end.

terminal_string_test() ->
    State = luerl_sandbox:init_workflow(),
    Flags = #{max_string_size=>{terminate,1024},max_time=>2000},
    [?assertEqual({error,string_too_long},luerl_sandbox:run(
        <<"pcall(function() return ",Expr/binary," end) return true">>,Flags,State))
     || Expr <- [<<"string.rep('x',1025)">>,<<"string.format('%1025s','x')">>,
                 <<"string.rep('x',1024)..'x'">>,
                 <<"table.concat({string.rep('x',1024),'x'})">>,
                 <<"string.gsub('xx','x',string.rep('y',1024))">>]],
    ?assertMatch({ok,[1024],_},luerl_sandbox:run(
        <<"return #string.rep('x',1024)">>,Flags,State)),
    ?assertMatch({ok,[false],_},luerl_sandbox:run(
        <<"local ok=pcall(string.rep,'x',1025) return ok">>,Flags#{max_string_size=>1024},State)).

decode_results_test() ->
    State = luerl_sandbox:init_workflow(),
    Flags = #{max_time=>2000, result_decoder=>fun(V) -> {self(),V} end},
    {decoded,{Pid,[<<"brief">>,42,[{<<"ok">>,true}]]}} =
        luerl_sandbox:run(<<"return 'brief',42,{ok=true}">>,Flags,State),
    ?assertNotEqual(self(),Pid),
    ?assertMatch({decoded,{_,[]}},luerl_sandbox:run(<<"return">>,Flags,State)),
    ?assertEqual({error,invalid_result},luerl_sandbox:run(
        <<"local x={} x.self=x return x">>,Flags,State)),
    ?assertEqual({error,invalid_result},luerl_sandbox:run(
        <<"return 1">>,Flags#{result_decoder=>fun(_) -> error(private) end},State)),
    ?assertEqual({error,syntax_error},luerl_sandbox:run(<<"return (">>,Flags,State)),
    ?assertEqual({error,script_error},luerl_sandbox:run(<<"error('private')">>,Flags,State)),
    ?assertExit(badarg,luerl_sandbox:run(<<"return 1">>,Flags#{result_decoder=>invalid},State)).

worker_evidence_test() ->
    Caller = self(),
    Tag = make_ref(),
    Stop = fun(_,_) -> Caller ! {Tag,self()}, exit(self(),kill) end,
    {ok,B} = luerl:set_table_keys_dec([<<"stop">>],Stop,luerl_sandbox:init_workflow()),
    Flags = #{max_time=>2000, result_decoder=>fun(V) -> V end},
    {error,{killed,Worker}} = luerl_sandbox:run(<<"stop()">>,Flags,B),
    receive {Tag,Reported} -> ?assertEqual(Worker,Reported) end.
