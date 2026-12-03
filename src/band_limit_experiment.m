function measurements = band_limit_experiment(imagePath,orders,outputDirectory)
%BAND_LIMIT_EXPERIMENT 只保留 8×8 DCT 的前 m×m 个低频系数：m 越小，画面越像 8×8 马赛克。
%   MEASUREMENTS = BAND_LIMIT_EXPERIMENT() 使用 data/demo_photo_1024_page.png，
%   对亮度 Y 逐块做 DCT，只保留左上角 m×m 个低频系数（其余置零）再 IDCT，
%   Cb/Cr 原样、按 BT.601 转回 RGB，量出像素域 PSNR 与保留系数比例。
%
%   m = 8 是恒等变换（64 项全留，PSNR 应为 Inf），所以默认只统计 m = 1…7；
%   m = 1 时整块只剩直流一项，画面退化成 8×8 马赛克，是这一页最直观的一档。
%
%   与网页 11 章（web/app.js 的 bandLimitedRGB）逐项同源：同一套 YCbCr 系数、
%   同一份 DCT/IDCT（jpeg_dct_web / jpeg_idct_web）、同样的四舍五入与截断规则。
%
%   输出 results/band_limit.csv 与 results/figures/07_band_limit.png。

if nargin<1 || isempty(imagePath)
    projectRoot = fileparts(fileparts(mfilename('fullpath')));
    imagePath = fullfile(projectRoot,'data','demo_photo_1024_page.png');
end
if nargin<2 || isempty(orders)
    orders = 1:7;
end
if nargin<3 || isempty(outputDirectory)
    outputDirectory = fullfile(fileparts(fileparts(mfilename('fullpath'))),'results');
end
if ~isfolder(outputDirectory)
    mkdir(outputDirectory);
end
validateattributes(orders,{'numeric'},{'vector','integer','>=',1,'<=',8});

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

% 每块只算一次 DCT，再按不同 m 取左上角子块：省掉重复的正变换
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

orders = orders(:);
count = numel(orders);
keptCount = zeros(count,1);
keptFraction = zeros(count,1);
psnrValues = zeros(count,1);
mseValues = zeros(count,1);
maeValues = zeros(count,1);
previews = cell(count,1);

for level = 1:count
    order = orders(level);
    mask = false(8);
    mask(1:order,1:order) = true;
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

    keptCount(level) = order^2;
    keptFraction(level) = order^2/64;
    psnrValues(level) = metrics.psnr;
    mseValues(level) = metrics.mse;
    maeValues(level) = metrics.mae;
    previews{level} = rgbOut;
end

measurements = table(orders,keptCount,keptFraction,psnrValues,mseValues,maeValues, ...
    'VariableNames',{'Order','KeptCoefficients','KeptFraction','PSNR','MSE','MAE'});
writetable(measurements,fullfile(outputDirectory,'band_limit.csv'));

% 答辩图：m = 1 / 2 / 4 / 8 四联图（m = 8 直接用原图当参照）。
% 与网页 11 章相同，取同一块 256×256 局部放大：整图缩到 340px 时 8×8 只有 2.7px，方块看不出来。
% 取景在画面高度 28% 处，即远景山脊与天空交界：上半平滑天空、下半山脊硬边缘，
% 低频截断时天空出断层、山脊变糊，两种失真同一块画面里都能看到（与 web/app.js 同一规则）。
cropSize = imageWidth/4;
cropColumn = round((imageWidth-cropSize)/2/8)*8;
cropRow = round(imageHeight*0.28/8)*8;
cropRows = cropRow+(1:cropSize);
cropColumns = cropColumn+(1:cropSize);
figurePath = fullfile(outputDirectory,'figures','07_band_limit.png');
if ~isfolder(fileparts(figurePath))
    mkdir(fileparts(figurePath));
end
showOrders = [8 4 2 1];
figure('Visible','off','Color','w','Position',[100 100 1200 340]);
tiledlayout(1,4,'Padding','compact','TileSpacing','compact');
for slot = 1:numel(showOrders)
    order = showOrders(slot);
    nexttile;
    if order==8
        imshow(rgb(cropRows,cropColumns,:));
        title(sprintf('全部 64 项 · 无截断'),'FontWeight','normal');
    else
        position = find(orders==order,1);
        imshow(previews{position}(cropRows,cropColumns,:));
        title(sprintf('%d×%d = %d 项 · %.2f dB',order,order,order^2,psnrValues(position)), ...
            'FontWeight','normal');
    end
    axis image off;
end
exportgraphics(gcf,figurePath,'Resolution',150);
close(gcf);

fprintf('band limit: m=1 PSNR %.2f dB, m=4 PSNR %.2f dB, m=7 PSNR %.2f dB\n', ...
    psnrValues(orders==1),psnrValues(orders==4),psnrValues(orders==7));
fprintf('written %s\n',fullfile(outputDirectory,'band_limit.csv'));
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
