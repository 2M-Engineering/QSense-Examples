function debugLog(arg1, arg2)
%DEBUGLOG Debug logging (Python: logging.getLogger("qsense").debug).
%   qsense.debugLog(true)        enable logging to the command window
%   qsense.debugLog(false)       disable it (default)
%   qsense.debugLog(msg)         log a message
%   qsense.debugLog(msg, ME)     log a message plus an MException report
persistent enabled
if isempty(enabled)
    enabled = false;
end
if nargin == 0
    return
end
if islogical(arg1)
    enabled = arg1;
    return
end
if ~enabled
    return
end
msg = char(arg1);
if nargin > 1 && isa(arg2, 'MException')
    msg = [msg newline getReport(arg2, 'basic')];
end
fprintf('[qsense] %s\n', msg);
end
