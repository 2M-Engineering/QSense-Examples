classdef Event < handle
    % Minimal stand-in for C# events. Handlers are called as handler(sender, arg).
    %
    %   ev.add(@myHandler)       % C#:  ev += myHandler
    %   ev.remove(@myHandler)    % C#:  ev -= myHandler
    %   ev.emit(sender, arg)     % raise the event (arg defaults to [])
    %
    % To be able to remove a handler later, keep the function handle you added
    % and pass that same handle to remove().

    properties (Access = private)
        handlers = {}
    end

    methods
        function add(obj, handler)
            obj.handlers{end+1} = handler;
        end

        function remove(obj, handler)
            % Like C#: remove the last matching subscription, ignore if absent.
            for i = numel(obj.handlers):-1:1
                if isequal(obj.handlers{i}, handler)
                    obj.handlers(i) = [];
                    break
                end
            end
        end

        function emit(obj, sender, arg)
            if nargin < 3
                arg = [];
            end
            snapshot = obj.handlers;
            for i = 1:numel(snapshot)
                snapshot{i}(sender, arg);
            end
        end
    end
end
