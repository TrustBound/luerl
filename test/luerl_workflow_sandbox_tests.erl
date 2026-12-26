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
