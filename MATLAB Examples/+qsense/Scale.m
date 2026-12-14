classdef Scale
    % Scale factors, indexed by the raw register value + 1 (MATLAB is 1-based):
    %   qsense.Scale.ACC(sensitivity + 1)
    %   qsense.Scale.GYR(sensitivity + 1)
    properties (Constant)
        ACC = [0.000061, 0.000488, 0.000122, 0.000244]
        GYR = [0.008750, 0.004375, 0.0175, 0.0, 0.035, 0.0, 0.07]
        MAG = 0.0015
    end
end
