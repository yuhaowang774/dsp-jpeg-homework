function summary = sampling_vs_quality_experiment(imagePath,outputDirectory,qualities,targetKilobytes)
%SAMPLING_VS_QUALITY_EXPERIMENT 等体积下「色度抽样」与「量化质量」的取舍实验。
%   SUMMARY = SAMPLING_VS_QUALITY_EXPERIMENT() 在 1024×1024 彩色源上回答一个问题：
%   给定同一个文件大小，比特应该花在「保留更多色度分辨率」上，还是花在
%   「更细的量化步长（更高 QF）」上？
%
%   实验不是比较相同 QF 的两张图——那样文件大小不同，没有可比性。做法是：
%     1) 对 4:4:4 / 4:2:2 / 4:2:0 三种采样，各自把 QF 从 1 扫到 100，
%        实测每条「文件字节数 → 质量」曲线（质量同时记录 RGB-PSNR、
%        Y-PSNR 与亮度 SSIM）；
%     2) 在三条曲线的公共体积区间内取若干目标体积，用线性插值求各采样
%        在该体积下的质量——只插值，不外推；
%     3) 对每个目标体积再取「最接近的整数 QF 实测点」落盘到
%        results/encoded_matched，作为插值结论的实测校验与肉眼证据。
%
%   口径说明（重要）：
%     * 体积一律指完整 JPEG 文件字节数（含 609 字节的头与标记），不是熵编码位数。
%       三种采样的头长度相同、1024 是 8 和 16 的整数倍，MCU 无补齐差异，
%       因此按文件字节比较对三种采样是公平的。
%     * RGB-PSNR 用三通道均方误差，色度下采样造成的色差会直接计入——这是
%       「看画面」的保守口径；Y-PSNR 单独把亮度误差摘出来，用来看清 4:2:0
%       到底把省下的比特让给了谁。
%     * SSIM 在 BT.601 亮度平面上算，11×11 高斯窗，与 PSNR 互补：
%       色度抽样在平坦区误差小，但结构/边缘损失在 SSIM 上更敏感。
%
%   输出：
%     results/sampling_vs_quality_curve.csv    三种采样 × 全 QF 的实测曲线
%     results/sampling_vs_quality_matched.csv  等体积插值结果与最近实测点
%     results/sampling_vs_quality.png          体积—质量曲线与等体积对比
%     results/encoded_matched/*.jpg            每个目标体积的最近整数 QF 实拍图
if nargin<1 || isempty(imagePath)
    projectRoot = fileparts(fileparts(mfilename('fullpath')));
    imagePath = fullfile(projectRoot,'data','demo_photo_1024_page.png');
end
if nargin<2 || isempty(outputDirectory)
    outputDirectory = fullfile(fileparts(fileparts(mfilename('fullpath'))),'results');
end
if nargin<3 || isempty(qualities)
    qualities = 1:100;
end
if nargin<4 || isempty(targetKilobytes)
    targetKilobytes = [40 60 90 130 180 250 340 430];
end
qualities = qualities(:)';
targetKilobytes = targetKilobytes(:)';
if ~isfolder(outputDirectory)
    mkdir(outputDirectory);
end

rgb = imread(imagePath);
assert(size(rgb,3)==3,'jpeg:Input','该实验需要 H×W×3 的彩色输入。');
% 变量名不用 height/width：它们是 table 的方法名，同名局部变量会让后面的
% height(matched) 被当成索引而报错。
[imageHeight,imageWidth,~] = size(rgb);
[~,imageName] = fileparts(imagePath);
pixelCount = imageHeight*imageWidth;
luma = luma_plane(rgb);

subsamplings = {'444','422','420'};
evidenceDirectory = fullfile(outputDirectory,'encoded_matched');
if ~isfolder(evidenceDirectory)
    mkdir(evidenceDirectory);
end

% ---------- 第一阶段：QF 密集扫描，得到三条体积—质量曲线 ----------
fprintf('等体积实验：源 %s（%d×%d），QF %d..%d，采样 4:4:4 / 4:2:2 / 4:2:0\n', ...
    imageName,imageWidth,imageHeight,qualities(1),qualities(end));
curveRecords = {};
curveIndex = 0;
started = tic;
for samplingIndex = 1:numel(subsamplings)
    subsampling = subsamplings{samplingIndex};
    for quality = qualities
        temporaryFile = [tempname '.jpg'];
        cleaner = onCleanup(@() delete_if_exists(temporaryFile));
        clock = tic;
        info = jpeg_encode_color(rgb,temporaryFile,quality,subsampling,'jpeg');
        reconstructed = jpeg_decode_color(temporaryFile);
        encodeSeconds = toc(clock);
        clear cleaner;
        delete_if_exists(temporaryFile);
        metrics = image_metrics(rgb,reconstructed);
        decodedLuma = luma_plane(reconstructed);
        lumaError = luma-decodedLuma;
        lumaMse = mean(lumaError(:).^2);
        if lumaMse==0
            lumaPsnr = Inf;
        else
            lumaPsnr = 10*log10(255^2/lumaMse);
        end
        curveIndex = curveIndex+1;
        curveRecords{curveIndex} = struct( ...
            'Image',string(imageName), ...
            'Subsampling',string(subsampling), ...
            'Quality',quality, ...
            'FileBytes',info.fileBytes, ...
            'BPP',8*info.fileBytes/pixelCount, ...
            'PSNR',metrics.psnr, ...
            'YPSNR',lumaPsnr, ...
            'SSIM',image_ssim(luma,decodedLuma), ...
            'EncodeSeconds',encodeSeconds); %#ok<AGROW>
    end
    fprintf('  %s 完成（%d 档）\n',subsampling,numel(qualities));
end
curve = struct2table([curveRecords{:}]);
writetable(curve,fullfile(outputDirectory,'sampling_vs_quality_curve.csv'));
fprintf('密集扫描完成，%.1f s。\n',toc(started));

% ---------- 第二阶段：等体积插值 ----------
[curveBpp,curvePsnr,curveSsim,curveYpsnr] = deal(cell(1,numel(subsamplings)));
for samplingIndex = 1:numel(subsamplings)
    rows = curve(curve.Subsampling==subsamplings{samplingIndex},:);
    [curveBpp{samplingIndex},curvePsnr{samplingIndex}] = monotone_curve(rows.BPP,rows.PSNR);
    [~,curveSsim{samplingIndex}] = monotone_curve(rows.BPP,rows.SSIM);
    [~,curveYpsnr{samplingIndex}] = monotone_curve(rows.BPP,rows.YPSNR);
end
lowBpp = max(cellfun(@(x) min(x),curveBpp));
highBpp = min(cellfun(@(x) max(x),curveBpp));
requestedBpp = 8*targetKilobytes*1024/pixelCount;
usable = requestedBpp>=lowBpp & requestedBpp<=highBpp;
if any(~usable)
    warning('jpeg:NoOverlap','目标 %s KB 超出三曲线公共区间 [%.0f, %.0f] KB，已跳过。', ...
        mat2str(targetKilobytes(~usable)),lowBpp*pixelCount/8/1024,highBpp*pixelCount/8/1024);
end
targetBpp = requestedBpp(usable);
targetKilobytes = targetKilobytes(usable);
assert(~isempty(targetBpp),'jpeg:NoOverlap','三条曲线没有公共体积区间，无法做等体积比较。');

matchedRecords = {};
matchedIndex = 0;
for targetIndex = 1:numel(targetBpp)
    target = targetBpp(targetIndex);
    for samplingIndex = 1:numel(subsamplings)
        subsampling = subsamplings{samplingIndex};
        rows = curve(curve.Subsampling==subsampling,:);
        [~,nearestIndex] = min(abs(rows.BPP-target));
        % 最近实测点：重新落盘一次，作为插值结论的可视证据。
        evidenceFile = fullfile(evidenceDirectory,sprintf('%s_%s_target%03dkb_q%03d.jpg', ...
            imageName,subsampling,targetKilobytes(targetIndex),rows.Quality(nearestIndex)));
        jpeg_encode_color(rgb,evidenceFile,rows.Quality(nearestIndex),subsampling,'jpeg');
        matchedIndex = matchedIndex+1;
        matchedRecords{matchedIndex} = struct( ...
            'Image',string(imageName), ...
            'TargetKB',targetKilobytes(targetIndex), ...
            'TargetBPP',target, ...
            'Subsampling',string(subsampling), ...
            'InterpPSNR',interp1(curveBpp{samplingIndex},curvePsnr{samplingIndex},target,'linear'), ...
            'InterpSSIM',interp1(curveBpp{samplingIndex},curveSsim{samplingIndex},target,'linear'), ...
            'InterpYPSNR',interp1(curveBpp{samplingIndex},curveYpsnr{samplingIndex},target,'linear'), ...
            'NearestQuality',rows.Quality(nearestIndex), ...
            'NearestFileBytes',rows.FileBytes(nearestIndex), ...
            'NearestPSNR',rows.PSNR(nearestIndex), ...
            'NearestSSIM',rows.SSIM(nearestIndex), ...
            'NearestYPSNR',rows.YPSNR(nearestIndex), ...
            'EvidenceFile',string(evidenceFile)); %#ok<AGROW>
    end
end
matched = struct2table([matchedRecords{:}]);

% 每个体积下谁最好：RGB-PSNR 与 SSIM 两个口径各判一次，避免只报有利的那个。
bestByPsnr = false(height(matched),1);
deltaPsnrTo444 = NaN(height(matched),1);
deltaSsimTo444 = NaN(height(matched),1);
for targetIndex = 1:numel(targetBpp)
    subset = find(matched.TargetKB==targetKilobytes(targetIndex));
    [~,bestOffset] = max(matched.InterpPSNR(subset));
    bestByPsnr(subset(bestOffset)) = true;
    base = subset(matched.Subsampling(subset)=="444");
    deltaPsnrTo444(subset) = matched.InterpPSNR(subset)-matched.InterpPSNR(base);
    deltaSsimTo444(subset) = matched.InterpSSIM(subset)-matched.InterpSSIM(base);
end
matched = addvars(matched,bestByPsnr,deltaPsnrTo444,deltaSsimTo444, ...
    'NewVariableNames',{'BestByPSNR','DeltaPSNRto444','DeltaSSIMto444'});
writetable(matched,fullfile(outputDirectory,'sampling_vs_quality_matched.csv'));

% ---------- 第三阶段：交叉点与绘图 ----------
crossover = crossover_point(curveBpp{3},curvePsnr{3},curveBpp{1},curvePsnr{1},lowBpp,highBpp);
plot_curves(curveBpp,curvePsnr,curveSsim,targetBpp, ...
    fullfile(outputDirectory,'sampling_vs_quality.png'));

summary = struct();
summary.curve = curve;
summary.matched = matched;
summary.lowBpp = lowBpp;
summary.highBpp = highBpp;
summary.targetKilobytes = targetKilobytes;
summary.crossoverBPP = crossover;
print_conclusion(matched,targetKilobytes,lowBpp,highBpp,crossover);
end

function [bppOut,psnrOut] = monotone_curve(bpp,psnr)
%MONOTONE_CURVE 同一体积可能出现多个 QF（比特数抖动），取该体积下的最高质量；
%   再做累积最大值，保证曲线单调，插值不会因局部回落产生伪交叉点。
[bppUnique,~,group] = unique(bpp);
psnrAtBpp = accumarray(group(:),psnr(:),[],@max);
bppOut = bppUnique;
psnrOut = cummax(psnrAtBpp);
end

function crossover = crossover_point(bppA,psnrA,bppB,psnrB,lowBpp,highBpp)
%CROSSOVER_POINT 求 A(4:2:0) 与 B(4:4:4) 曲线在公共区间内的交点体积；
%   用 256 点网格采样差值后找第一个变号区间做线性插值，无交点返回 NaN。
grid = linspace(lowBpp,highBpp,256);
difference = interp1(bppA,psnrA,grid,'linear')-interp1(bppB,psnrB,grid,'linear');
crossover = NaN;
for index = 1:numel(grid)-1
    if difference(index)==0
        crossover = grid(index);
        return;
    end
    if sign(difference(index))~=sign(difference(index+1))
        weight = difference(index)/(difference(index)-difference(index+1));
        crossover = grid(index)+weight*(grid(index+1)-grid(index));
        return;
    end
end
end

function plot_curves(bpp,psnrCurve,ssimCurve,targetBpp,filename)
%PLOT_CURVES 左图看 PSNR，右图看 SSIM；横轴用文件大小（KB）的对数刻度，
%   因为实验区间跨越一个数量级。竖虚线标出所有等体积比较点。
styles = {'-','--','-.'};
colors = {[0.15 0.15 0.15],[0.00 0.45 0.74],[0.85 0.20 0.20]};
names = {'4:4:4','4:2:2','4:2:0'};
figures = figure('Color','w','Position',[100 100 1180 460]);
cleanup = onCleanup(@() close(figures));
for panel = 1:2
    subplot(1,2,panel);
    hold on;
    for samplingIndex = 1:numel(bpp)
        if panel==1
            qualityCurve = psnrCurve{samplingIndex};
            yLabel = 'RGB-PSNR (dB)';
        else
            qualityCurve = ssimCurve{samplingIndex};
            yLabel = 'SSIM（亮度平面）';
        end
        kilobytes = bpp{samplingIndex}*1048576/8/1024;
        plot(kilobytes,qualityCurve,styles{samplingIndex},'Color',colors{samplingIndex}, ...
            'LineWidth',1.6,'DisplayName',names{samplingIndex});
    end
    for targetIndex = 1:numel(targetBpp)
        xline(targetBpp(targetIndex)*1048576/8/1024,':','Color',[0.6 0.6 0.6], ...
            'HandleVisibility','off');
    end
    set(gca,'XScale','log');
    grid on;
    box off;
    xlabel('完整 JPEG 文件大小 (KB)');
    ylabel(yLabel);
    title(sprintf('等体积对比：%s',yLabel));
    legend('Location','southeast');
    hold off;
end
sgtitle(sprintf('1024×1024 源：同一体积下，色度抽样与量化质量的取舍（虚线为比较体积）'));
savefig(figures,[filename '.fig']);
print(figures,filename,'-dpng','-r150');
clear cleanup;
fprintf('已写出 %s 与同名 .fig\n',filename);
end

function print_conclusion(matched,targetKilobytes,lowBpp,highBpp,crossover)
%PRINT_CONCLUSION 控制台结论：逐体积列三采样的 PSNR/SSIM 与相对 4:4:4 的差。
fprintf('\n=== 等体积比较（RGB-PSNR / SSIM，括号内为相对 4:4:4）===\n');
fprintf('%8s %10s %10s %10s %10s %10s %10s\n','体积KB','444 PSNR','422 PSNR','420 PSNR', ...
    '444 SSIM','422 SSIM','420 SSIM');
for targetIndex = 1:numel(targetKilobytes)
    subset = matched(matched.TargetKB==targetKilobytes(targetIndex),:);
    [~,order] = ismember(subset.Subsampling,["444","422","420"]);
    [~,rank] = sort(order);
    subset = subset(rank,:);
    fprintf('%8.0f',targetKilobytes(targetIndex));
    for rowIndex = 1:height(subset)
        fprintf(' %7.2f(%+5.2f)',subset.InterpPSNR(rowIndex),subset.DeltaPSNRto444(rowIndex));
    end
    for rowIndex = 1:height(subset)
        fprintf(' %6.4f(%+6.4f)',subset.InterpSSIM(rowIndex),subset.DeltaSSIMto444(rowIndex));
    end
    fprintf('\n');
end
fprintf('\n公共体积区间：%.3f–%.3f bpp（约 %.0f–%.0f KB）\n', ...
    lowBpp,highBpp,lowBpp*1048576/8/1024,highBpp*1048576/8/1024);
if isnan(crossover)
    fprintf('4:2:0 与 4:4:4 在公共区间内没有交叉点：PSNR 上由同一条曲线全程领先。\n');
else
    fprintf('4:2:0 与 4:4:4 的 PSNR 交叉点约在 %.3f bpp（约 %.0f KB）。\n', ...
        crossover,crossover*1048576/8/1024);
    if crossover>lowBpp
        fprintf('  低于该体积：4:2:0 更划算（省下的色度比特换 Y 精度）。\n');
    end
    if crossover<highBpp
        fprintf('  高于该体积：4:4:4 更划算（色度分辨率成为瓶颈）。\n');
    end
end
end

function value = luma_plane(rgb)
%LUMA_PLANE BT.601 亮度，取整规则与 run_color_experiment 的 page_planes 一致。
if size(rgb,3)==1
    value = double(rgb);
    return;
end
value = round(0.299*double(rgb(:,:,1))+0.587*double(rgb(:,:,2))+0.114*double(rgb(:,:,3)));
end

function delete_if_exists(filename)
if isfile(filename)
    delete(filename);
end
end
