function measurements = band_limit_compare_experiment(imagePath,outputDirectory)
%BAND_LIMIT_COMPARE_EXPERIMENT 频带截断的对照仿真：留低频 vs 留高频 vs 全丢。
%   MEASUREMENTS = BAND_LIMIT_COMPARE_EXPERIMENT() 使用 data/demo_photo_1024_page.png，
%   对亮度 Y 逐块做 8×8 DCT，按掩膜决定保留哪些系数，再 IDCT 回像素域；
%   Cb/Cr 一律原样（与网页 11 章一致，只截亮度）。
%
%   六个用例（与网页 11 章六张图一一对应）：
%     full   保留 64 项（原图，PSNR = Inf）
%     low4   只留左上 4×4 低频，16 项
%     low1   只剩 DC，1 项
%     none   全部置零，0 项
%     high4  去掉左上 4×4，保留其余 48 项高频
%     high1  去掉 DC，保留其余 63 项
%
%   输出 results/band_limit_compare.csv 与 results/figures/07b_band_limit_compare.png。

if nargin<1 || isempty(imagePath)
    projectRoot = fileparts(fileparts(mfilename('fullpath')));
    imagePath = fullfile(projectRoot,'data','demo_photo_1024_page.png');
end
if nargin<2 || isempty(outputDirectory)
    outputDirectory = fullfile(fileparts(fileparts(mfilename('fullpath'))),'results');
end
if ~isfolder(outputDirectory)
    mkdir(outputDirectory);
end

rgb = imread(imagePath);
assert(size(rgb,3)==3,'jpeg:Input','需要彩色 PNG（data/demo_photo_1024_page.png）。');
assert(mod(size(rgb,1),8)==0 && mod(size(rgb,2),8)==0,'jpeg:Input','图像边长必须是 8 的整数倍。');
tables = jpeg_tables();
transform = tables.transform;
[imageHeight,imageWidth,~] = size(rgb);

% 与网页 Codec.rgbToYCbCr() 相同：BT.601 系数 + 四舍五入（远离零）
red = double(rgb(:,:,1));
green = double(rgb(:,:,2));
blue = double(rgb(:,:,3));
luma = round(0.299*red+0.587*green+0.114*blue);
cbPlane = round(128-0.168736*red-0.331264*green+0.5*blue);
crPlane = round(128+0.5*red-0.418688*green-0.081312*blue);

% 每块只算一次 DCT，再按不同掩膜取子集：六个用例共用同一批系数
blockRows = imageHeight/8;
blockColumns = imageWidth/8;
coefficientBank = zeros(8,8,blockRows*blockColumns);
index = 0;
for blockRow = 1:blockRows
    for blockColumn = 1:blockColumns
        rows = (blockRow-1)*8+(1:8);
        columns = (blockColumn-1)*8+(1:8);
        index = index+1;
        coefficientBank(:,:,index) = jpeg_dct_web(luma(rows,columns)-128,transform);
    end
end

names = {'full','low4','low1','none','high4','high1'};
modes = {'low','low','low','none','high','high'};
orders = [8 4 1 0 4 1];
labels = {'原图 64 项（含 DCT 往返）','只留低频 4×4 · 16 项','只剩 DC · 1 项', ...
          '全部置零 · 0 项','只留高频 · 48 项','去掉 DC · 63 项'};

count = numel(names);
keptCount = zeros(count,1);
keptFraction = zeros(count,1);
psnrValues = zeros(count,1);
mseValues = zeros(count,1);
maeValues = zeros(count,1);
previews = cell(count,1);

for level = 1:count
    mask = local_keep_mask(modes{level},orders(level));
    reconstructedLuma = zeros(imageHeight,imageWidth);
    index = 0;
    for blockRow = 1:blockRows
        for blockColumn = 1:blockColumns
            index = index+1;
            coefficients = coefficientBank(:,:,index);
            coefficients(~mask) = 0;
            block = jpeg_idct_web(coefficients,transform)+128;
            rows = (blockRow-1)*8+(1:8);
            columns = (blockColumn-1)*8+(1:8);
            reconstructedLuma(rows,columns) = min(255,max(0,round(block)));
        end
    end

    rgbOut = local_ycbcr_to_rgb(reconstructedLuma,cbPlane,crPlane);
    metrics = image_metrics(rgb,rgbOut);

    keptCount(level) = nnz(mask);
    keptFraction(level) = nnz(mask)/64;
    psnrValues(level) = metrics.psnr;
    mseValues(level) = metrics.mse;
    maeValues(level) = metrics.mae;
    previews{level} = rgbOut;
end

caseNames = names(:);
caseLabels = labels(:);
caseModes = modes(:);
caseOrders = orders(:);
measurements = table(caseNames,caseLabels,caseModes,caseOrders,keptCount,keptFraction, ...
    psnrValues,mseValues,maeValues,'VariableNames', ...
    {'Case','Label','Mode','Order','KeptCoefficients','KeptFraction','PSNR','MSE','MAE'});
writetable(measurements,fullfile(outputDirectory,'band_limit_compare.csv'));

% 答辩图：2×3 六联图，与网页 11 章同一块 256×256 局部（同一裁剪起点）
cropSize = imageWidth/4;
cropColumn = round((imageWidth-cropSize)/2/8)*8;
cropRow = round((imageHeight-cropSize)/2/8)*8+96;
cropRows = cropRow+(1:cropSize);
cropColumns = cropColumn+(1:cropSize);
figurePath = fullfile(outputDirectory,'figures','07b_band_limit_compare.png');
if ~isfolder(fileparts(figurePath))
    mkdir(fileparts(figurePath));
end
figure('Visible','off','Color','w','Position',[80 80 1180 820]);
tiledlayout(2,3,'Padding','compact','TileSpacing','compact');
for level = 1:count
    nexttile;
    imshow(previews{level}(cropRows,cropColumns,:));
    if isinf(psnrValues(level))
        title(sprintf('%s · PSNR = ∞',labels{level}),'FontWeight','normal');
    else
        title(sprintf('%s · %.2f dB',labels{level},psnrValues(level)),'FontWeight','normal');
    end
    axis image off;
end
exportgraphics(gcf,figurePath,'Resolution',150);
close(gcf);

fprintf('band limit compare:\n');
for level = 1:count
    fprintf('  %-6s %-2d 项  PSNR %6.2f dB\n',names{level},keptCount(level),psnrValues(level));
end
fprintf('written %s\n',fullfile(outputDirectory,'band_limit_compare.csv'));
end

function mask = local_keep_mask(mode,order)
%与网页 bandLimitPlane() 完全一致的掩膜规则：
%  low  → 保留左上 order×order
%  high → 清零左上 order×order，保留其余
%  none → 一个都不留
mask = false(8);
switch mode
    case 'low'
        mask(1:order,1:order) = true;
    case 'high'
        keep = true(8);
        keep(1:order,1:order) = false;
        mask = keep;
    otherwise
        mask = false(8);
end
end

function rgb = local_ycbcr_to_rgb(y,cb,cr)
%与网页 ycbcrToRgb()、src/jpeg_decode_color.m 的 ycbcr_to_rgb 相同系数与取整规则。
cbValue = cb-128;
crValue = cr-128;
rgb = zeros([size(y),3],'uint8');
rgb(:,:,1) = uint8(min(255,max(0,round(y+1.402*crValue))));
rgb(:,:,2) = uint8(min(255,max(0,round(y-0.344136*cbValue-0.714136*crValue))));
rgb(:,:,3) = uint8(min(255,max(0,round(y+1.772*cbValue))));
end
