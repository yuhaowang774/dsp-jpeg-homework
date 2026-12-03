function result = run_project()
%RUN_PROJECT JPEG大作业一键入口，目标环境MATLAB R2024b。
%   在项目根目录执行 run_project。全程只用基础MATLAB，不要求任何工具箱。
%   本轮流程：边界测试 → 载入1024彩色输入 → 3种量化策略×3种采样×10个QF
%   实测 → 等码率插值 → 等体积抽样/质量取舍 → 5组图 → 网页参考数据 → 中文纪要。
root = fileparts(mfilename('fullpath'));
oldPath = path;
pathGuard = onCleanup(@() path(oldPath));
addpath(fullfile(root,'src'),fullfile(root,'tests'));
outputDirectory = fullfile(root,'results');
if ~isfolder(outputDirectory)
    mkdir(outputDirectory);
end
% 日志保留MATLAB真实版本和控制台进度，不伪造运行环境。
% diary 默认追加写入，先删掉旧日志，保证日志只对应本次运行。
logFile = fullfile(outputDirectory,'matlab_run.log');
diary('off');
if isfile(logFile)
    delete(logFile);
end
diary(logFile);
diaryGuard = onCleanup(@() diary('off'));
fprintf('JPEG experiment | MATLAB %s | release %s\n',version,version('-release'));
% 结果在 R2024b 上生成；其他版本只提示不阻断，避免评阅机版本不同就无法运行。
if ~strcmp(version('-release'),'2024b')
    warning('jpeg:Release','本项目在 MATLAB R2024b 上验证，当前为 R%s，结果应一致但未逐位核对。', ...
        version('-release'));
end
started = tic;
testResults = run_tests(fullfile(outputDirectory,'tests'));
dataset = load_color_dataset(fullfile(root,'data'));
% QF是量化表的缩放因子，不是百分比画质；覆盖低、中、高码率。
qualities = [5 10 20 35 50 65 80 90 95 100];
[measurements,reference] = run_color_experiment( ...
    fullfile(root,'data','demo_photo_1024_page.png'),qualities,outputDirectory);
matched = compare_matched_rates(measurements);
writetable(matched,fullfile(outputDirectory,'matched_rate_comparison.csv'));
plot_experiments(dataset,measurements,outputDirectory);
% 量化失真实验：固定测试窗只改 QF，量出系数误差、块效应与振铃随步长的走势。
% 窗口、量化表与 DCT/IDCT 与网页 11 章同源，两边数值应逐项对齐。
quantDistortion = quant_distortion_experiment( ...
    fullfile(root,'data','demo_photo_1024_page.png'), ...
    [5 8 12 16 20 25 32 40 50 65 80 95],outputDirectory);
% 实验三：频带截断。不动量化表，只留左上角 m×m 个低频系数，看画面怎么退成 8×8 马赛克。
% 与网页 11 章的 bandLimitPlane() 同源，两边 PSNR 应逐档相同。
bandLimit = band_limit_experiment( ...
    fullfile(root,'data','demo_photo_1024_page.png'),1:7,outputDirectory);
% 实验三·对照：同一套系数分别"只留低频 / 只留高频 / 全部置零"，六个用例与网页六张图一一对应。
bandLimitCompare = band_limit_compare_experiment( ...
    fullfile(root,'data','demo_photo_1024_page.png'),outputDirectory);
% QF 性价比：20 档扫一遍，量「每多花 10% 体积换多少 dB」，找性价比最高的档位。
qfValue = qf_value_experiment( ...
    fullfile(root,'data','demo_photo_1024_page.png'),[5:5:95 100],'420',outputDirectory);
% 实验五：等码率下比三种色度采样。判据从「同一 QF 比体积」换成「同一文件大小比画质」，
% 这段最耗时（3 采样 × 25 档 QF 走完整编解码），结论与固定 QF 的对比相反。
equalBpp = equal_bpp_subsampling_experiment();
% 实验四：等体积下「色度抽样 vs 量化质量」。三种采样各扫 60 档 QF，
% 在公共体积区间内做插值比较；180 组编码解码约 8 分钟，是流程中最重的一步。
samplingQuality = sampling_vs_quality_experiment( ...
    fullfile(root,'data','demo_photo_1024_page.png'),outputDirectory, ...
    [1:1:20 22:2:60 62:2:100],[40 60 90 130 180 250 340 430]);
% 自编频率加权30组回写网页，供10.1页与逐位断言使用。
export_color_reference(fullfile(outputDirectory,'color_reference.json'), ...
    fullfile(root,'web','color_reference.js'));
elapsedSeconds = toc(started);
write_experiment_report(measurements,matched,testResults,elapsedSeconds,outputDirectory);
result.measurements = measurements;
result.matchedRates = matched;
result.reference = reference;
result.tests = testResults;
result.quantDistortion = quantDistortion;
result.bandLimit = bandLimit;
result.bandLimitCompare = bandLimitCompare;
result.qfValue = qfValue;
result.equalBpp = equalBpp;
result.samplingQuality = samplingQuality;
result.release = version('-release');
result.elapsedSeconds = elapsedSeconds;
save(fullfile(outputDirectory,'experiment_results.mat'),'result');
fprintf('DONE: %d measurements (%d jpg), elapsed %.1f s.\n', ...
    height(measurements),numel(dir(fullfile(outputDirectory,'encoded_color','*.jpg'))),elapsedSeconds);
fprintf('Results: %s\n',outputDirectory);
end
