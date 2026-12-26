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

-module(luerl_string_limit_tests).

-include_lib("eunit/include/eunit.hrl").

%% The max_string_size control flag of luerl_sandbox stops the Lua code
%% building a string longer than the limit, with a Lua error which
%% pcall can catch. Without the flag nothing changes.

-define(MAX, 1024).

%% Run S in the sandbox with a max string size of ?MAX bytes.
limited(S) ->
    case luerl_sandbox:run(S, #{max_string_size => ?MAX}, luerl_sandbox:init()) of
        {ok,Ret,_} -> Ret;
        {lua_error,E,_} -> {lua_error,E}
    end.

%% Run S in the sandbox with the default flags.
unlimited(S) ->
    {ok,Ret,_} = luerl_sandbox:run(S, #{}, luerl_sandbox:init()),
    Ret.

%% Run S without the sandbox.
plain(S) ->
    {ok,Ret,_} = luerl:do(S, luerl:init()),
    Ret.

-define(TOO_LONG, {lua_error,string_too_long}).

concat_test_() ->
    S = <<"local s = string.rep('x', 1000) return #(s .. string.rep('y', 24))">>,
    T = <<"local s = string.rep('x', 1000) return #(s .. string.rep('y', 25))">>,
    [?_assertEqual([1024], limited(S)),
     ?_assertEqual(?TOO_LONG, limited(T)),
     %% A doubling loop stops at the limit.
     ?_assertEqual(?TOO_LONG,
                   limited(<<"local s = 'x' for i = 1, 40 do s = s .. s end">>))].

rep_test_() ->
    [?_assertEqual([1024], limited(<<"return #string.rep('ab', 512)">>)),
     ?_assertEqual(?TOO_LONG, limited(<<"return #string.rep('x', 1025)">>)),
     ?_assertEqual([1023], limited(<<"return #string.rep('x', 512, ',')">>)),
     ?_assertEqual(?TOO_LONG, limited(<<"return #string.rep('x', 513, ',')">>)),
     ?_assertEqual([0], limited(<<"return #string.rep('x', 0)">>)),
     %% The size is checked before the string is built.
     ?_assertEqual(?TOO_LONG, limited(<<"return string.rep('x', 10000000)">>))].

table_concat_test_() ->
    T = <<"local t = {} for i = 1, N do t[i] = string.rep('x', 11) end ">>,
    [?_assertEqual([1023],
                   limited(<<"local N = 93 ", T/binary, "return #table.concat(t)">>)),
     ?_assertEqual(?TOO_LONG,
                   limited(<<"local N = 94 ", T/binary, "return #table.concat(t)">>)),
     %% The separators count.
     ?_assertEqual(?TOO_LONG,
                   limited(<<"local N = 50 ", T/binary,
                             "return #table.concat(t, string.rep(',', 10))">>))].

format_test_() ->
    S = <<"local s = string.rep('x', 510) ">>,
    [?_assertEqual([1024],
                   limited(<<S/binary, "return #string.format('%s%s%d', s, s, 1234)">>)),
     ?_assertEqual(?TOO_LONG,
                   limited(<<S/binary, "return #string.format('%s%s%d', s, s, 12345)">>)),
     ?_assertEqual(?TOO_LONG,
                   limited(<<S/binary, "return #string.format('%s%s.....', s, s)">>))].

gsub_test_() ->
    S = <<"local s = string.rep('x', 100) ">>,
    [?_assertEqual([1000],
                   limited(<<S/binary, "return #string.gsub(s, 'x', '%0%0%0%0%0%0%0%0%0%0')">>)),
     ?_assertEqual(?TOO_LONG,
                   limited(<<S/binary, "return string.gsub(s, 'x', '%0%0%0%0%0%0%0%0%0%0%0')">>)),
     ?_assertEqual(?TOO_LONG,
                   limited(<<S/binary, "return string.gsub(s, 'x', function (c) return c:rep(11) end)">>)),
     ?_assertEqual(?TOO_LONG,
                   limited(<<S/binary, "return string.gsub(s, 'x', {x = string.rep('y', 11)})">>))].

os_date_test_() ->
    [?_assertEqual([4], limited(<<"return #os.date('%Y', 0)">>)),
     ?_assertEqual(?TOO_LONG, limited(<<"return os.date(string.rep('%c', 100), 0)">>))].

pcall_test_() ->
    [?_assertEqual([false,<<"string length overflow">>],
                   limited(<<"return pcall(string.rep, 'x', 1025)">>)),
     ?_assertEqual([false,<<"string length overflow">>],
                   limited(<<"local s = string.rep('x', 1000) "
                             "return pcall(function () return s .. s end)">>))].

%% Without the flag the same code builds the long strings.
no_limit_test_() ->
    Ss = [<<"return #(string.rep('x', 1000) .. string.rep('y', 25))">>,
          <<"return #string.rep('x', 513, ',')">>,
          <<"local t = {} for i = 1, 94 do t[i] = string.rep('x', 11) end "
            "return #table.concat(t)">>,
          <<"local s = string.rep('x', 510) "
            "return #string.format('%s%s%d', s, s, 12345)">>,
          <<"return #string.gsub(string.rep('x', 100), 'x', '%0%0%0%0%0%0%0%0%0%0%0')">>,
          <<"return #os.date(string.rep('%Y', 300), 0)">>],
    Es = [[1025],[1025],[1034],[1025],[1100],[1200]],
    [?_assertEqual(Es, [ unlimited(S) || S <- Ss ]),
     ?_assertEqual(Es, [ plain(S) || S <- Ss ])].

%% A bad flag value is refused.
bad_flag_test() ->
    ?assertExit(badarg, luerl_sandbox:run(<<"return 1">>, #{max_string_size => -1},
                                          luerl_sandbox:init())).

format_extent_test_() ->
    [?_assertEqual([1024], limited(<<"return #string.format('a%1023s','x')">>)),
     ?_assertEqual(?TOO_LONG, limited(<<"return string.format('ab%1023s','x')">>)),
     ?_assertEqual(?TOO_LONG, limited(<<"return string.format('%1025c',65)">>)),
     ?_assertEqual(?TOO_LONG, limited(<<"return string.format('x%.1024d',1)">>)),
     ?_assertEqual(?TOO_LONG, limited(<<"return string.format('x%.1024f',1)">>)),
     ?_assertEqual([1], limited(<<"return #string.format('%.1025s','x')">>)),
     ?_assertEqual([1], limited(<<"return #string.format('%.1025g',1)">>)),
     ?_assertEqual([1025], unlimited(<<"return #string.format('%1025s','x')">>))].

%% With the sandbox heap fixture, constructing the discarded padding
%% would terminate the worker before it could return the string error.
format_before_padding_test() ->
    Heap = #{size => 100000, kill => true, error_logger => false},
    Flags = #{max_time => 2000, max_string_size => ?MAX,
              spawn_opts => [{max_heap_size,Heap}]},
    ?assertMatch({lua_error,string_too_long,_},
                 luerl_sandbox:run(<<"return string.format('%100000s','x')">>,
                                   Flags, luerl_sandbox:init_workflow())).
