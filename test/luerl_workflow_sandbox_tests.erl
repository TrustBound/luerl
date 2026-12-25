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
