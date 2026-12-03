function result = equal_bpp_subsampling_experiment(mode,qualities,outputDirectory)
%EQUAL_BPP_SUBSAMPLING_EXPERIMENT 等码率下 4:4:4 / 4:2:2 / 4:2:0 的取舍实验。
%   RESULT = EQUAL_BPP_SUBSAMPLING_EXPERIMENT() 固定「每像素比特 bpp」再比画质，
%   回答的问题不是「同一 QF 谁体积小」，而是「同一个文件大小，像素预算该怎么
%   在亮度和色度之间分配」。
%
%   做法：三种采样各扫一遍 QF，逐档走完整编码→解码，得到三条 PSNR–bpp 曲线；
%   只在三条曲线共同覆盖的 bpp 区间内做线性插值（不外推），逐档比总 PSNR。
%   再反过来问一次：达到同一 PSNR，4:2:2 / 4:2:0 需要多花多少体积。
%
%   口径（与 measurements.csv 保持一致）：
%     BPP             = 8 × 完整 .jpg 文件字节 / (宽×高)，含表、标记与 FF00 填充
%     PSNR            = 解码 RGB 与原始 RGB 的像素域 PSNR
%     YPSNR           = Y 分量平面直接比较，不经 RGB 往返
%     CbPSNR/CrPSNR   = 上采样后的全分辨率色度平面与原始 Cb/Cr 比较，
%                       因此色度下采样造成的误差全部计入，这正是色度误差地板
%
%   用法：
%     equal_bpp_subsampling_experiment                     % 标准 T.81 频率加权表
%     equal_bpp_subsampling_experiment('uniform')          % 等步长对照（稳健性检查）
%
%   输出（suffix 在 mode='uniform' 时为 _uniform）：
%     results/equal_bpp_raw<suffix>.csv           逐档实测点
%     results/equal_bpp_comparison<suffix>.csv    等 bpp 插值对比
%     results/equal_quality_comparison<suffix>.csv 等 PSNR 的码率代价
%     results/figures/09_equal_bpp_subsampling<suffix>.png/.pdf
if nargin<1 || isempty(mode)
    mode = 'jpeg';
end
if nargin<2 || isempty(qualities)
    % 低码率段稀疏、高码率段 QF 100 附近陡增，尾部加密以压住插值误差。
    qualities = [5 8 11 14 18 22 26 30 35 40 45 50 55 60 65 70 75 80 84 88 92 95 97 99 100];
end
if nargin<3 || isempty(outputDirectory)
    outputDirectory = fullfile(fileparts(fileparts(mfilename('fullpath'))),'results');
end
mode = validatestring(mode,{'jpeg','uniform'});
qualities = qualities(:);
validateattributes(qualities,{'numeric'},{'vector','integer','>=',1,'<=',100});
if ~isfolder(outputDirectory)
    mkdir(outputDirectory);
end
if mode=="uniform"
    suffix = "_uniform";
else
    suffix = "";
end

projectRoot = fileparts(fileparts(mfilename('fullpath')));
imagePath = fullfile(projectRoot,'data','demo_photo_1024_page.png');
rgb = imread(imagePath);
assert(size(rgb,3)==3,'jpeg:Input','需要彩色 PNG（data/demo_photo_1024_page.png）。');
[imageHeight,imageWidth,~] = size(rgb);
verify_source_pixels(imagePath,rgb,projectRoot);
source = source_planes(rgb);
[~,imageName] = fileparts(imagePath);

encodedDirectory = fullfile(outputDirectory,'encoded_equal_bpp');
if ~isfolder(encodedDirectory)
    mkdir(encodedDirectory);
end

subsamplings = {'444','422','420'};
subsamplingLabels = {'4:4:4','4:2:2','4:2:0'};
count = numel(subsamplings)*numel(qualities);
subsamplingColumn = strings(count,1);
qualityColumn = zeros(count,1);
fileBytesColumn = zeros(count,1);
bppColumn = zeros(count,1);
psnrColumn = zeros(count,1);
yPsnrColumn = zeros(count,1);
cbPsnrColumn = zeros(count,1);
crPsnrColumn = zeros(count,1);

index = 0;
for subsamplingIndex = 1:numel(subsamplings)
    subsampling = subsamplings{subsamplingIndex};
    for level = 1:numel(qualities)
        quality = qualities(level);
        filePath = fullfile(encodedDirectory,sprintf('%s_%s_%s_q%03d.jpg', ...
            imageName,mode,subsampling,quality));
        info = jpeg_encode_color(rgb,filePath,quality,subsampling,mode);
        [decoded,decodedInfo] = jpeg_decode_color(filePath);
        assert(double(isequal(info.quantized,decodedInfo.quantized))==1, ...
            'jpeg:Roundtrip','量化系数不能精确往返：%s',filePath);
        index = index+1;
        subsamplingColumn(index) = string(subsampling);
        qualityColumn(index) = quality;
        fileBytesColumn(index) = info.fileBytes;
        bppColumn(index) = info.bpp;
        psnrColumn(index) = psnr_of(double(rgb),double(decoded));
        yPsnrColumn(index) = psnr_of(source.y,decodedInfo.planes{1}(1:imageHeight,1:imageWidth));
        cbPsnrColumn(index) = psnr_of(source.cb,decodedInfo.cbFull);
        crPsnrColumn(index) = psnr_of(source.cr,decodedInfo.crFull);
        fprintf('%-3s QF%3d: bpp=%6.3f PSNR=%6.3f (Y %6.3f | Cb %6.3f | Cr %6.3f)\n', ...
            subsampling,quality,bppColumn(index),psnrColumn(index), ...
            yPsnrColumn(index),cbPsnrColumn(index),crPsnrColumn(index));
    end
end

modeColumn = repmat(string(mode),count,1);
raw = table(modeColumn,subsamplingColumn,qualityColumn,fileBytesColumn,bppColumn, ...
    psnrColumn,yPsnrColumn,cbPsnrColumn,crPsnrColumn, ...
    'VariableNames',{'Mode','Subsampling','Quality','FileBytes','BPP','PSNR', ...
    'YPSNR','CbPSNR','CrPSNR'});
writetable(raw,fullfile(outputDirectory,['equal_bpp_raw' char(suffix) '.csv']));

% 三条曲线各自去重、按 bpp 升序，并对 PSNR 做累计最大，保证可逆插值。
curves = struct([]);
for subsamplingIndex = 1:numel(subsamplings)
    rows = raw.Subsampling==subsamplings{subsamplingIndex};
    curve = build_curve(raw.BPP(rows),raw.PSNR(rows), ...
        raw.YPSNR(rows),raw.CbPSNR(rows),raw.CrPSNR(rows));
    curve.subsampling = subsamplings{subsamplingIndex};
    curve.label = subsamplingLabels{subsamplingIndex};
    curves = [curves curve]; %#ok<AGROW>
    if curve.reversals>0
        fprintf('注意：%s 曲线有 %d 处 PSNR 回落，已按累计最大处理。\n', ...
            curve.subsampling,curve.reversals);
    end
end

% 只在三条曲线共同覆盖的区间内插值，绝不外推。
low = max(arrayfun(@(c) c.bpp(1),curves));
high = min(arrayfun(@(c) c.bpp(end),curves));
bppCandidates = [0.4 0.6 0.8 1.0 1.2 1.5 2.0 2.5 3.0 4.0 5.0 6.0];
bppTargets = bppCandidates(bppCandidates>=low & bppCandidates<=high);
assert(numel(bppTargets)>=2,'jpeg:Coverage','三种采样的 bpp 区间重叠不足，无法做等码率对比。');

targetBPP = bppTargets(:);
psnr444 = zeros(numel(targetBPP),1);
psnr422 = zeros(numel(targetBPP),1);
psnr420 = zeros(numel(targetBPP),1);
psnrY444 = zeros(numel(targetBPP),1);
psnrY422 = zeros(numel(targetBPP),1);
psnrY420 = zeros(numel(targetBPP),1);
psnrCb444 = zeros(numel(targetBPP),1);
psnrCb422 = zeros(numel(targetBPP),1);
psnrCb420 = zeros(numel(targetBPP),1);
for level = 1:numel(targetBPP)
    target = targetBPP(level);
    psnr444(level) = interpolate(curves(1),target);
    psnr422(level) = interpolate(curves(2),target);
    psnr420(level) = interpolate(curves(3),target);
    psnrY444(level) = interpolate_series(curves(1).bpp,curves(1).yPsnr,target);
    psnrY422(level) = interpolate_series(curves(2).bpp,curves(2).yPsnr,target);
    psnrY420(level) = interpolate_series(curves(3).bpp,curves(3).yPsnr,target);
    psnrCb444(level) = interpolate_series(curves(1).bpp,curves(1).cbPsnr,target);
    psnrCb422(level) = interpolate_series(curves(2).bpp,curves(2).cbPsnr,target);
    psnrCb420(level) = interpolate_series(curves(3).bpp,curves(3).cbPsnr,target);
end
delta422 = psnr422-psnr444;
delta420 = psnr420-psnr444;
best = strings(numel(targetBPP),1);
for level = 1:numel(targetBPP)
    values = [psnr444(level) psnr422(level) psnr420(level)];
    [~,winner] = max(values);
    best(level) = string(subsamplingLabels{winner});
end

comparison = table(targetBPP,psnr444,psnr422,psnr420,delta422,delta420, ...
    psnrY444,psnrY422,psnrY420,psnrCb444,psnrCb422,psnrCb420,best, ...
    'VariableNames',{'TargetBPP','PSNR444','PSNR422','PSNR420','Delta422vs444', ...
    'Delta420vs444','Y444','Y422','Y420','Cb444','Cb422','Cb420','Best'});
writetable(comparison,fullfile(outputDirectory,['equal_bpp_comparison' char(suffix) '.csv']));

% 反向问题：达到同一 PSNR，另两种采样要多花多少体积。
psnrLow = max(arrayfun(@(c) c.psnr(1),curves));
psnrHigh = min(arrayfun(@(c) c.psnr(end),curves));
psnrCandidates = [26 28 30 32 34 36 38];
psnrTargets = psnrCandidates(psnrCandidates>=psnrLow & psnrCandidates<=psnrHigh);
if isempty(psnrTargets)
    psnrTargets = linspace(psnrLow,psnrHigh,3);
end
targetPSNR = psnrTargets(:);
bpp444 = zeros(numel(targetPSNR),1);
bpp422 = zeros(numel(targetPSNR),1);
bpp420 = zeros(numel(targetPSNR),1);
for level = 1:numel(targetPSNR)
    bpp444(level) = invert(curves(1),targetPSNR(level));
    bpp422(level) = invert(curves(2),targetPSNR(level));
    bpp420(level) = invert(curves(3),targetPSNR(level));
end
overhead422 = 100*(bpp422./bpp444-1);
overhead420 = 100*(bpp420./bpp444-1);

qualityComparison = table(targetPSNR,bpp444,bpp422,bpp420,overhead422,overhead420, ...
    'VariableNames',{'TargetPSNR','BPP444','BPP422','BPP420', ...
    'BytesOverhead422Percent','BytesOverhead420Percent'});
writetable(qualityComparison,fullfile(outputDirectory,['equal_quality_comparison' char(suffix) '.csv']));

plot_equal_bpp(curves,comparison,qualityComparison,outputDirectory,suffix);

fprintf('\n等码率区间 %.3f–%.3f bpp（三种采样共同覆盖）：\n',low,high);
for level = 1:numel(targetBPP)
    fprintf('  %4.2f bpp：4:4:4 %6.2f dB | 4:2:2 %6.2f (%+.2f) | 4:2:0 %6.2f (%+.2f) → %s\n', ...
        targetBPP(level),psnr444(level),psnr422(level),delta422(level), ...
        psnr420(level),delta420(level),best(level));
end
fprintf('\n各格式 PSNR 上限（QF=100 时量化表为全 1，剩下的误差只能来自色度下采样）：\n');
for subsamplingIndex = 1:numel(curves)
    fprintf('  %s：%.2f dB\n',curves(subsamplingIndex).label, ...
        curves(subsamplingIndex).psnr(end));
end
fprintf('\n等画质代价（相对 4:4:4 的体积）：\n');
for level = 1:numel(targetPSNR)
    fprintf('  %4.1f dB：4:4:4 %5.3f bpp | 4:2:2 %+6.1f%% | 4:2:0 %+6.1f%%\n', ...
        targetPSNR(level),bpp444(level),overhead422(level),overhead420(level));
end

result.raw = raw;
result.comparison = comparison;
result.qualityComparison = qualityComparison;
result.curves = curves;
result.mode = string(mode);
end

function verify_source_pixels(imagePath,rgb,projectRoot)
%VERIFY_SOURCE_PIXELS 与 data/page_pixels.json 的通道和比对，防止换图凑数。
manifestPath = fullfile(projectRoot,'data','page_pixels.json');
if ~isfile(manifestPath)
    warning('jpeg:NoManifest','缺少 data/page_pixels.json，跳过像素来源校验。');
    return;
end
manifest = jsondecode(fileread(manifestPath));
[~,name,extension] = fileparts(imagePath);
targetFile = ['data/',name,extension];
sums = [sum(sum(rgb(:,:,1))),sum(sum(rgb(:,:,2))),sum(sum(rgb(:,:,3)))];
for index = 1:numel(manifest.images)
    entry = manifest.images(index);
    if strcmp(entry.file,targetFile)
        assert(isequal(double(sums(:))',double(entry.channelSums(:))'), ...
            'jpeg:WrongPixels','该PNG与网页像素不一致，请用 tools/export_page_photo.py 重新导出。');
        return;
    end
end
warning('jpeg:NoManifest','清单中没有 %s，跳过像素来源校验。',name);
end

function planes = source_planes(rgb)
%SOURCE_PLANES 与 jpeg_encode_color 内部相同的 BT.601 取整规则。
red = double(rgb(:,:,1));
green = double(rgb(:,:,2));
blue = double(rgb(:,:,3));
planes.y = round(0.299*red+0.587*green+0.114*blue);
planes.cb = round(128-0.168736*red-0.331264*green+0.5*blue);
planes.cr = round(128+0.5*red-0.418688*green-0.081312*blue);
end

function value = psnr_of(original,reconstructed)
%PSNR_OF 峰值 255；完全一致时返回 Inf，交给下游统一剔除。
difference = original-reconstructed;
mse = mean(difference(:).^2);
if mse==0
    value = Inf;
else
    value = 10*log10(255^2/mse);
end
end

function curve = build_curve(bpp,psnrValue,yPsnr,cbPsnr,crPsnr)
%BUILD_CURVE 同一 bpp 只保留最高 PSNR，按升序排列并保证单调不减。
valid = isfinite(bpp) & bpp>0 & isfinite(psnrValue);
bpp = bpp(valid);
[bppUnique,~,groups] = unique(bpp);
psnrValue = accumarray(groups,psnrValue(valid),[],@max);
yPsnr = accumarray(groups,yPsnr(valid),[],@max);
cbPsnr = accumarray(groups,cbPsnr(valid),[],@max);
crPsnr = accumarray(groups,crPsnr(valid),[],@max);
[bppUnique,order] = sort(bppUnique);
psnrValue = psnrValue(order);
yPsnr = yPsnr(order);
cbPsnr = cbPsnr(order);
crPsnr = crPsnr(order);
curve.bpp = bppUnique;
curve.reversals = sum(diff(psnrValue)<-1e-9);
curve.psnr = cummax(psnrValue);
curve.yPsnr = cummax(yPsnr);
curve.cbPsnr = cummax(cbPsnr);
curve.crPsnr = cummax(crPsnr);
end

function value = interpolate(curve,target)
%INTERPOLATE 只做区间内线性插值；越界直接报错，避免外推被当成实测。
assert(target>=curve.bpp(1) && target<=curve.bpp(end), ...
    'jpeg:NoExtrapolation','%.4f bpp 超出 %.4f–%.4f 的实测范围。', ...
    target,curve.bpp(1),curve.bpp(end));
value = interp1(curve.bpp,curve.psnr,target,'linear');
end

function value = interpolate_series(bpp,series,target)
%INTERPOLATE_SERIES 分量曲线用的同一套区间内插值。
value = interp1(bpp,series,target,'linear');
end

function bpp = invert(curve,target)
%INVERT 由目标 PSNR 反查 bpp；先把 PSNR 去重成严格递增，再插值。
[psnrUnique,firstIndex] = unique(curve.psnr);
bppAtPsnr = curve.bpp(firstIndex);
assert(target>=psnrUnique(1) && target<=psnrUnique(end), ...
    'jpeg:NoExtrapolation','%.2f dB 超出色度采样可达范围。',target);
bpp = interp1(psnrUnique,bppAtPsnr,target,'linear');
end

function plot_equal_bpp(curves,comparison,qualityComparison,outputDirectory,suffix)
%PLOT_EQUAL_BPP 答辩图：等码率比画质，再把差距拆回亮度与色度。
figureDirectory = fullfile(outputDirectory,'figures');
if ~isfolder(figureDirectory)
    mkdir(figureDirectory);
end
colors = [0.11 0.31 0.85; 0.76 0.25 0.05; 0.06 0.46 0.43];
styles = {'-o','--s',':^'};
figureHandle = figure('Visible','off','Color','w','Position',[80 80 1420 900], ...
    'DefaultAxesFontName',chinese_font(),'DefaultTextFontName',chinese_font(), ...
    'DefaultAxesFontSize',11);
layout = tiledlayout(figureHandle,2,2,'Padding','compact','TileSpacing','compact');

% 面板1：三条率失真曲线，虚线标出各自的 PSNR 上限（色度误差地板）。
axesHandle = nexttile(layout);
hold(axesHandle,'on');
low = max(arrayfun(@(c) c.bpp(1),curves));
high = min(arrayfun(@(c) c.bpp(end),curves));
for index = 1:numel(curves)
    plot(axesHandle,curves(index).bpp,curves(index).psnr,styles{index}, ...
        'Color',colors(index,:),'LineWidth',1.6,'MarkerSize',5);
    plot(axesHandle,[low high],[curves(index).psnr(end) curves(index).psnr(end)],':', ...
        'Color',colors(index,:),'LineWidth',1.2);
end
set(axesHandle,'XScale','log');
xlabel(axesHandle,'完整文件码率 / bit·pixel^{-1}');
ylabel(axesHandle,'RGB 全图 PSNR / dB');
title(axesHandle,'等码率比画质：虚线为 QF=100 的上限','FontWeight','normal');
legend(axesHandle,{curves.label},'Location','southeast','FontSize',9,'Box','off');
style_axes(axesHandle);

% 面板2：相对 4:4:4 的 dB 差，0 线以上即更划算。
axesHandle = nexttile(layout);
hold(axesHandle,'on');
plot(axesHandle,comparison.TargetBPP,comparison.Delta422vs444,'--s', ...
    'Color',colors(2,:),'LineWidth',1.6,'MarkerSize',5);
plot(axesHandle,comparison.TargetBPP,comparison.Delta420vs444,':^', ...
    'Color',colors(3,:),'LineWidth',1.6,'MarkerSize',5);
plot(axesHandle,[low high],[0 0],'-','Color',[0.35 0.35 0.35],'LineWidth',1);
set(axesHandle,'XScale','log');
xlabel(axesHandle,'完整文件码率 / bit·pixel^{-1}');
ylabel(axesHandle,'PSNR 差 / dB（相对 4:4:4）');
title(axesHandle,'同一码率下的胜负：交点决定取舍','FontWeight','normal');
legend(axesHandle,{'4:2:2','4:2:0'},'Location','southeast','FontSize',9,'Box','off');
style_axes(axesHandle);

% 面板3：亮度分量——三种采样几乎重合，说明短板不在亮度。
axesHandle = nexttile(layout);
hold(axesHandle,'on');
plot(axesHandle,comparison.TargetBPP,comparison.Y444,'-o', ...
    'Color',colors(1,:),'LineWidth',1.6,'MarkerSize',5);
plot(axesHandle,comparison.TargetBPP,comparison.Y422,'--s', ...
    'Color',colors(2,:),'LineWidth',1.4,'MarkerSize',4);
plot(axesHandle,comparison.TargetBPP,comparison.Y420,':^', ...
    'Color',colors(3,:),'LineWidth',1.4,'MarkerSize',4);
set(axesHandle,'XScale','log');
xlabel(axesHandle,'完整文件码率 / bit·pixel^{-1}');
ylabel(axesHandle,'Y 分量 PSNR / dB');
title(axesHandle,'亮度：4:2:0 的 Y 反而最高（省下的位给了亮度）','FontWeight','normal');
legend(axesHandle,{curves.label},'Location','southeast','FontSize',9,'Box','off');
style_axes(axesHandle);

% 面板4：色度分量——4:2:0 在低码率处还有余量，高码率处被下采样误差封顶。
axesHandle = nexttile(layout);
hold(axesHandle,'on');
plot(axesHandle,comparison.TargetBPP,comparison.Cb444,'-o', ...
    'Color',colors(1,:),'LineWidth',1.6,'MarkerSize',5);
plot(axesHandle,comparison.TargetBPP,comparison.Cb422,'--s', ...
    'Color',colors(2,:),'LineWidth',1.4,'MarkerSize',4);
plot(axesHandle,comparison.TargetBPP,comparison.Cb420,':^', ...
    'Color',colors(3,:),'LineWidth',1.4,'MarkerSize',4);
set(axesHandle,'XScale','log');
xlabel(axesHandle,'完整文件码率 / bit·pixel^{-1}');
ylabel(axesHandle,'Cb 分量 PSNR / dB');
title(axesHandle,'色度：下采样把上限封死（Cr 同趋势）','FontWeight','normal');
legend(axesHandle,{curves.label},'Location','southeast','FontSize',9,'Box','off');
style_axes(axesHandle);

title(layout,'等码率下的采样取舍：低码率牺牲色度换亮度，高码率必须留色度', ...
    'FontName',chinese_font(),'FontSize',17);
exportgraphics(figureHandle,fullfile(figureDirectory, ...
    ['09_equal_bpp_subsampling' char(suffix) '.png']),'Resolution',200);
exportgraphics(figureHandle,fullfile(figureDirectory, ...
    ['09_equal_bpp_subsampling' char(suffix) '.pdf']),'ContentType','vector');
close(figureHandle);
end

function style_axes(axesHandle)
%STYLE_AXES 弱网格、无外框，黑白打印仍能靠线型区分。
grid(axesHandle,'on');
set(axesHandle,'Box','off','GridAlpha',0.13,'LineWidth',0.8);
end

function name = chinese_font()
%CHINESE_FONT 图中有中文，按 Windows/macOS/Linux 常见字体依次回退。
persistent cached
if isempty(cached)
    candidates = {'Microsoft YaHei','Microsoft YaHei UI','SimHei','PingFang SC', ...
        'Heiti SC','Hiragino Sans GB','Noto Sans SC','Noto Sans CJK SC', ...
        'Source Han Sans SC','WenQuanYi Micro Hei'};
    available = listfonts;
    cached = get(groot,'defaultAxesFontName');
    for index = 1:numel(candidates)
        if any(strcmpi(available,candidates{index}))
            cached = candidates{index};
            break;
        end
    end
end
name = cached;
end
