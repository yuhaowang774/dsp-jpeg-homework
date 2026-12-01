function measurements = quant_distortion_experiment(imagePath,qualities,outputDirectory)
%QUANT_DISTORTION_EXPERIMENT 量化步长 → 系数误差 → 块效应 / 振铃 的逐步实测。
%   MEASUREMENTS = QUANT_DISTORTION_EXPERIMENT() 使用 data/demo_photo_1024_page.png
%   中心 192×192 的亮度窗口，只改质量因子 QF，逐块走完 DCT→量化→反量化→IDCT，
%   量出四条指标。窗口位置、量化表、DCT/IDCT 实现与网页 11 章（web/app.js 的
%   qfExpLevel / qfExpBlockiness / qfExpRinging）逐项同源，两边结果可以直接对照。
%
%   四条指标：
%     CoefRms     反量化系数 Fq·q 与原始系数 F 的均方根误差（系数域）
%     PSNR        分析窗内的像素域 PSNR（dB）
%     Blockiness  原图平坦处（|Δ原图|≤3）在 8 倍数边界上的平均 |Δ重建|（灰度级）
%     Ringing     3×3 平坦且 5×5 内有强边缘处，平均 |重建−原图|（灰度级）
%
%   输出 results/quant_distortion.csv 与 results/figures/06_quant_distortion.png。

if nargin<1 || isempty(imagePath)
    projectRoot = fileparts(fileparts(mfilename('fullpath')));
    imagePath = fullfile(projectRoot,'data','demo_photo_1024_page.png');
end
if nargin<2 || isempty(qualities)
    qualities = [5 8 12 16 20 25 32 40 50 65 80 95];
end
if nargin<3 || isempty(outputDirectory)
    outputDirectory = fullfile(fileparts(fileparts(mfilename('fullpath'))),'results');
end
if ~isfolder(outputDirectory)
    mkdir(outputDirectory);
end
validateattributes(qualities,{'numeric'},{'vector','integer','>=',1,'<=',100});

rgb = imread(imagePath);
assert(size(rgb,3)==3,'jpeg:Input','需要彩色 PNG（data/demo_photo_1024_page.png）。');
tables = jpeg_tables();
transform = tables.transform;

% 与网页 qfExpPlane() 相同：BT.601 亮度不取整（保留浮点），中心窗口起点对齐 8。
plane = 0.299*double(rgb(:,:,1))+0.587*double(rgb(:,:,2))+0.114*double(rgb(:,:,3));
[imageHeight,imageWidth] = size(plane);
windowSize = 192;
windowColumn = round((imageWidth-windowSize)/2/8)*8+1;
windowRow = round((imageHeight-windowSize)/2/8)*8+1;
origin = plane(windowRow:windowRow+windowSize-1,windowColumn:windowColumn+windowSize-1);

qualities = qualities(:);
count = numel(qualities);
coefRmsValues = zeros(count,1);
psnrValues = zeros(count,1);
blockinessValues = zeros(count,1);
ringingValues = zeros(count,1);
maxErrorValues = zeros(count,1);
reconstructions = cell(count,1);

for level = 1:count
    quality = qualities(level);
    quant = jpeg_quant_table_color(quality);
    quant = quant.lum;
    reconstructed = zeros(windowSize);
    coefficientSquareSum = 0;
    coefficientCount = 0;
    for blockRow = 1:windowSize/8
        for blockColumn = 1:windowSize/8
            rows = (blockRow-1)*8+(1:8);
            columns = (blockColumn-1)*8+(1:8);
            block = origin(rows,columns)-128;
            coefficients = jpeg_dct_web(block,transform);
            quantized = round(coefficients./quant);
            dequantized = quantized.*quant;
            difference = dequantized-coefficients;
            coefficientSquareSum = coefficientSquareSum+sum(difference(:).^2);
            coefficientCount = coefficientCount+numel(coefficients);
            restored = jpeg_idct_web(dequantized,transform)+128;
            reconstructed(rows,columns) = min(255,max(0,restored));
        end
    end
    errorMap = reconstructed-origin;
    coefRmsValues(level) = sqrt(coefficientSquareSum/coefficientCount);
    psnrValues(level) = psnr_of(origin,reconstructed);
    blockinessValues(level) = blockiness_of(origin,reconstructed);
    ringingValues(level) = ringing_of(origin,reconstructed);
    maxErrorValues(level) = max(abs(errorMap(:)));
    reconstructions{level} = reconstructed;
    fprintf('quant_distortion: QF=%3d | coefRms %.2f | PSNR %.2f dB | block %.2f | ring %.2f\n', ...
        quality,coefRmsValues(level),psnrValues(level),blockinessValues(level),ringingValues(level));
end

measurements = table(qualities,coefRmsValues,psnrValues,blockinessValues,ringingValues, ...
    maxErrorValues, ...
    'VariableNames',{'Quality','CoefRms','PSNR','Blockiness','Ringing','MaxError'});
writetable(measurements,fullfile(outputDirectory,'quant_distortion.csv'));

figureDirectory = fullfile(outputDirectory,'figures');
if ~isfolder(figureDirectory)
    mkdir(figureDirectory);
end
plot_quant_distortion(measurements,origin,reconstructions,windowSize,figureDirectory);
end

function value = psnr_of(origin,reconstructed)
difference = reconstructed-origin;
mse = mean(difference(:).^2);
if mse<=0
    value = Inf;
else
    value = 10*log10(255^2/mse);
end
end

function value = blockiness_of(origin,reconstructed)
% 只看“原图本来平坦”的相邻像素：块边界算台阶、块内算对照，原图内容被排除。
horizontalOrigin = abs(diff(origin,1,2));
verticalOrigin = abs(diff(origin,1,1));
horizontalRecon = abs(diff(reconstructed,1,2));
verticalRecon = abs(diff(reconstructed,1,1));
boundaryColumns = mod(1:size(horizontalOrigin,2),8)==0;
boundaryRows = mod((1:size(verticalOrigin,1))',8)==0;
stairValues = [horizontalRecon(horizontalOrigin<=3 & repmat(boundaryColumns,size(horizontalOrigin,1),1)); ...
    verticalRecon(verticalOrigin<=3 & repmat(boundaryRows,1,size(verticalOrigin,2)))];
if isempty(stairValues)
    value = 0;
else
    value = mean(stairValues);
end
end

function value = ringing_of(origin,reconstructed)
% 自身 3×3 平坦、但 5×5 内有强边缘的像素：本该与边缘无关，偏了就是振铃。
rows = 4:size(origin,1)-3;
columns = 4:size(origin,2)-3;
localMaximum = -inf(numel(rows),numel(columns));
localMinimum = inf(numel(rows),numel(columns));
for dy = -1:1
    for dx = -1:1
        patch = origin(rows+dy,columns+dx);
        localMaximum = max(localMaximum,patch);
        localMinimum = min(localMinimum,patch);
    end
end
isFlat = (localMaximum-localMinimum)<=6;
hasStrongEdge = false(numel(rows),numel(columns));
for dy = -2:2
    for dx = -2:2
        gradient = abs(origin(rows+dy,columns+dx+1)-origin(rows+dy,columns+dx-1))+ ...
            abs(origin(rows+dy+1,columns+dx)-origin(rows+dy-1,columns+dx));
        hasStrongEdge = hasStrongEdge | gradient>60;
    end
end
mask = isFlat & hasStrongEdge;
if ~any(mask(:))
    value = 0;
    return;
end
difference = abs(reconstructed(rows,columns)-origin(rows,columns));
value = mean(difference(mask));
end

function plot_quant_distortion(measurements,origin,reconstructions,windowSize,figureDirectory)
% 上排四条指标曲线，下排 原图与三档重建的绝对误差（同一增益）。
qualities = measurements.Quality;
figureHandle = figure('Visible','off','Position',[80 80 1600 900],'Color','w');
layout = tiledlayout(figureHandle,2,4,'Padding','compact','TileSpacing','compact');

panels = { ...
    measurements.PSNR,'PSNR（分析窗，Y）','dB',[0.11 0.31 0.85]; ...
    measurements.CoefRms,'系数 RMS 误差','系数',[0.76 0.25 0.05]; ...
    measurements.Blockiness,'块效应台阶','灰度级',[0.05 0.46 0.43]; ...
    measurements.Ringing,'振铃过冲','灰度级',[0.49 0.23 0.91]};
for index = 1:size(panels,1)
    axesHandle = nexttile(layout);
    plot(axesHandle,qualities,panels{index,1},'-o','Color',panels{index,4}, ...
        'MarkerFaceColor',panels{index,4},'MarkerSize',5,'LineWidth',1.6);
    grid(axesHandle,'on');
    xlabel(axesHandle,'质量因子 QF');
    ylabel(axesHandle,panels{index,3});
    title(axesHandle,panels{index,2},'FontSize',11);
    set(axesHandle,'FontSize',9,'Color',[1 1 1]);
end

% 误差图共用同一增益：按中间档（QF=20）的最大误差定标，与网页一致。
middleQuality = 20;
if ~any(qualities==middleQuality)
    middleQuality = qualities(round(numel(qualities)/2));
end
middleIndex = find(qualities==middleQuality,1);
gain = 255/max(1,measurements.MaxError(middleIndex));
showQuality = [50 20 5];
showQuality = showQuality(ismember(showQuality,qualities));
if isempty(showQuality)
    showQuality = qualities([1 end]);
end

axesHandle = nexttile(layout);
imagesc(axesHandle,origin);
axis(axesHandle,'image');
axis(axesHandle,'off');
colormap(axesHandle,gray(256));
clim(axesHandle,[0 255]);
title(axesHandle,sprintf('原图 | %d×%d | Y',windowSize,windowSize),'FontSize',11);

for index = 1:numel(showQuality)
    position = find(qualities==showQuality(index),1);
    axesHandle = nexttile(layout);
    difference = abs(reconstructions{position}-origin)*gain;
    imagesc(axesHandle,min(255,difference));
    axis(axesHandle,'image');
    axis(axesHandle,'off');
    colormap(axesHandle,hot(256));
    clim(axesHandle,[0 255]);
    title(axesHandle,sprintf('QF %d | 误差 ×%.1f | 最大 %.0f 级',showQuality(index),gain, ...
        measurements.MaxError(position)),'FontSize',11);
end

exportgraphics(figureHandle,fullfile(figureDirectory,'06_quant_distortion.png'),'Resolution',150);
exportgraphics(figureHandle,fullfile(figureDirectory,'06_quant_distortion.pdf'),'ContentType','vector');
close(figureHandle);
end
