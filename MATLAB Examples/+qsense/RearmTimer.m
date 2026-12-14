classdef RearmTimer < handle
    % Re-armable one-shot timer.
    %
    % start() is a no-op while the timer is already running (it does not restart
    % it), like System.Timers.Timer. stop() cancels a pending timer. After the
    % timer fires it is idle again, so the callback may call start() to re-arm.
    %
    % MATLAB timer callbacks only run while MATLAB is idle (at the prompt, or
    % inside pause / drawnow / waitfor), so scripts must pause() to let them run.

    properties (Access = private)
        interval
        callback
        timerObj = []
        token = 0
    end

    methods
        function obj = RearmTimer(interval, callback)
            obj.interval = interval;
            obj.callback = callback;
        end

        function start(obj)
            if ~isempty(obj.timerObj)
                return
            end
            obj.token = obj.token + 1;
            tok = obj.token;
            t = timer('ExecutionMode', 'singleShot', ...
                      'StartDelay', obj.interval, ...
                      'TimerFcn', @(~, ~) obj.fire_(tok), ...
                      'StopFcn', @(src, ~) delete(src));
            obj.timerObj = t;
            start(t);
        end

        function stop(obj)
            if isempty(obj.timerObj)
                return
            end
            t = obj.timerObj;
            obj.timerObj = [];
            obj.token = obj.token + 1;   % invalidates a callback that is already queued
            if isvalid(t)
                stop(t);
            end
        end

        function delete(obj)
            obj.stop();
        end
    end

    methods (Access = private)
        function fire_(obj, tok)
            if tok ~= obj.token || isempty(obj.timerObj)
                return   % stopped while waiting
            end
            obj.timerObj = [];
            try
                obj.callback();
            catch ME
                qsense.debugLog('Timer callback failed', ME);
            end
        end
    end
end
