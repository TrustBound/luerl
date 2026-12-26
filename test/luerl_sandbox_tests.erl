%% Copyright (C) 2025 Robert Virding, Dave Lucia
%%
%% Licensed under the Apache License, Version 2.0 (the "License");
%% you may not use this file except in compliance with the License.
%% You may obtain a copy of the License at
%%
%%       http://www.apache.org/licenses/LICENSE-2.0
%%
%% Unless required by applicable law or agreed to in writing, software
%% distributed under the License is distributed on an "AS IS" BASIS,
%% WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
%% See the License for the specific language governing permissions and
%% limitations under the License.

-module(luerl_sandbox_tests).

-include_lib("eunit/include/eunit.hrl").

%% Running Lua code with luerl_sandbox:run/3 and its control flags.

%% Run S in the sandbox and return the reply and the time in msecs.
timed_run(S, Flags, St) ->
    T0 = erlang:monotonic_time(millisecond),
    Reply = luerl_sandbox:run(S, Flags, St),
    {Reply,erlang:monotonic_time(millisecond) - T0}.

%% max_time is kept when max_reductions is also set, even when the
%% script waits in an Erlang function and uses no reductions.
max_time_with_max_reductions_test() ->
    Slow = fun(_, St) -> receive after 2000 -> ok end, {[],St} end,
    {ok,St} = luerl:set_table_keys_dec([<<"slow">>], Slow, luerl_sandbox:init()),
    Flags = #{max_time => 200, max_reductions => 1000000000,
              reduction_interval => 4294967295},
    self() ! {error,unrelated},
    {Reply,Time} = timed_run(<<"slow()">>, Flags, St),
    ?assertEqual({messages,[{error,unrelated}]}, process_info(self(), messages)),
    receive {error,unrelated} -> ok end,
    ?assertEqual({error,timeout}, Reply),
    ?assert(Time < 1000).
%% A script process which exits is reported at once with its exit
%% reason, not as a timeout when max_time is up.
exit_reason_test() ->
    Crash = fun(_, _) -> exit(boom) end,
    {ok,St} = luerl:set_table_keys_dec([<<"crash">>], Crash, luerl_sandbox:init()),
    {Reply,Time} = timed_run(<<"crash()">>, #{max_time => 2000}, St),
    ?assertEqual({error,boom}, Reply),
    ?assert(Time < 1000).

%% A script process killed by a heap limit in spawn_opts is also
%% reported at once.
heap_limit_test() ->
    Flags = #{max_time => 2000,
              spawn_opts => [{max_heap_size,#{size => 100000}}]},
    S = <<"local t = {} for i = 1, 10000000 do t[i] = i end">>,
    {Reply,Time} = timed_run(S, Flags, luerl_sandbox:init()),
    ?assertEqual({error,killed}, Reply),
    ?assert(Time < 1000).

%% No message from the script process is left in the mailbox.
empty_mailbox_test() ->
    {ok,[1],_} = luerl_sandbox:run(<<"return 1">>, #{}, luerl_sandbox:init()),
    ?assertEqual({messages,[]}, process_info(self(), messages)).

%% Only the reply of the script process is taken from the mailbox, an
%% unrelated {error,_} message is left there.
unrelated_message_test() ->
    self() ! {error,unrelated},
    Reply = luerl_sandbox:run(<<"return 1">>, #{}, luerl_sandbox:init()),
    ?assertMatch({ok,[1],_}, Reply),
    ?assertEqual({messages,[{error,unrelated}]}, process_info(self(), messages)),
    receive {error,unrelated} -> ok end.

interval_validation_test() ->
    State = luerl_sandbox:init_workflow(),
    Base = #{max_time => 2000, max_reductions => 1000000000},
    ?assertExit(badarg, luerl_sandbox:run(<<"return 1">>, Base, State)),
    [?assertExit(badarg, luerl_sandbox:run(<<"return 1">>,
                 Base#{reduction_interval => I}, State))
     || I <- [-1,0,0.5,1.0,infinity,4294967296]],
    [?assertMatch({ok,[1],_}, luerl_sandbox:run(<<"return 1">>,
                  Base#{reduction_interval => I}, State))
     || I <- [1,4294967295]].

exit_during_sampling_test() ->
    Crash = fun(_, _) -> exit(boom) end,
    {ok,St} = luerl:set_table_keys_dec([<<"crash">>], Crash, luerl_sandbox:init_workflow()),
    Flags = #{max_time => 2000, max_reductions => 1000000000,
              reduction_interval => 4294967295},
    {Reply,Time} = timed_run(<<"crash()">>, Flags, St),
    ?assertEqual({error,boom}, Reply),
    ?assert(Time < 1000),
    ?assertEqual({messages,[]}, process_info(self(), messages)).

%% Reuse the workflow spike's CPU-bound fixture with the minimum interval.
active_reduction_check_test() ->
    Flags = #{max_time => 60000, max_reductions => 5000000, reduction_interval => 1},
    {error,{reductions,Used}} = luerl_sandbox:run(<<"while true do end">>, Flags,
                                                 luerl_sandbox:init_workflow()),
    ?assert(Used >= 5000000),
    ?assertEqual({messages,[]}, process_info(self(), messages)).

%% Use the same script and host timings as the slow-host fixture above.
child_state() ->
    Child = fun(_, S) ->
                    Caller = self(),
                    Tag = make_ref(),
                    Job = spawn(fun() ->
                                        receive after 1000 -> Caller ! {Tag,7} end
                                end),
                    {ok,Value} = luerl_sandbox:await_reply(Job,Tag),
                    {[Value],S}
            end,
    {ok,St} = luerl:set_table_keys_dec([<<"child">>], Child, luerl_sandbox:init_workflow()),
    St.

child_wait_test() ->
    self() ! {make_ref(),pause,unrelated},
    ?assertMatch({ok,[14],_}, luerl_sandbox:run(<<"return child()+child()">>,
                                              #{max_time => 200},child_state())),
    ?assertMatch({messages,[{_,pause,unrelated}]}, process_info(self(),messages)),
    receive {_,pause,unrelated} -> ok end.

child_wait_sampled_test() ->
    Flags = #{max_time => 200, max_reductions => 1000000000,
              reduction_interval => 4294967295},
    ?assertMatch({ok,[7],_}, luerl_sandbox:run(<<"return child()">>,Flags,child_state())).

child_wait_resumes_test() ->
    Slow = fun(_, S) -> receive after 2000 -> ok end, {[],S} end,
    {ok,St} = luerl:set_table_keys_dec([<<"slow">>],Slow,child_state()),
    ?assertEqual({error,timeout},luerl_sandbox:run(<<"child(); slow()">>,
                                                  #{max_time => 200},St)).

child_exit_test() ->
    Crash = fun(_, S) ->
                    Job = spawn(fun() -> receive go -> exit(boom) end end),
                    Job ! go,
                    {error,Reason} = luerl_sandbox:await_reply(Job,make_ref()),
                    {[Reason =:= boom orelse Reason =:= noproc],S}
            end,
    {ok,St} = luerl:set_table_keys_dec([<<"child">>],Crash,luerl_sandbox:init_workflow()),
    ?assertMatch({ok,[true],_},luerl_sandbox:run(<<"return child()">>,#{max_time => 2000},St)),
    ?assertEqual({messages,[]},process_info(self(),messages)).
