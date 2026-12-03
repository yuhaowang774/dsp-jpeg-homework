function measurements = qf_value_experiment(imagePath,qualities,subsampling,outputDirectory)
%QF_VALUE_EXPERIMENT 扫 QF 量“体积换画质”的边际收益，找性价比最高的档位。
%   MEASUREMENTS = QF_VALUE_EXPERIMENT() 用 data/demo_photo_1024_page.png、
%   4:2:0 采样、QF = 5:5:95 再加 100，逐档走完整编码→解码，量出：
%     FileBytes / BPP        完整 .jpg 文件字节与每像素比特（含表、标记与 FF00 填充）
%     PSNR                   与原始 RGB 的像素域 PSNR（dB）
%     CompressionRatio       原始字节（宽×高×3）/ 文件字节
%     DeltaPSNR              相对上一档多出的 dB
%     DeltaBytesPercent      相对上一档体积涨了百分之几
%     DBPer10Percent         每多花 10% 体积能换多少 dB（性价比的核心读数）
%     BytesPercentPerDB      多换 1 dB 要加多少百分比体积
%
%   口径与网页 10 章一致：编码器就是本项目的 jpeg_encode_color（T.81 K.1/K.2 +
%   标准 Huffman），解码走 jpeg_decode_color，PSNR 由 image_metrics 算 RGB 全图。
%
%   输出 results/qf_value.csv 与 results/figures/08_qf_value.png。

if nargin<1 || isempty(imagePath)
    projectRoot = fileparts(fileparts(mfilename('fullpath')));
    imagePath = fullfile(projectRoot,'data','demo_photo_1024_page.png');
end
if nargin<2 || isempty(qualities)
    qualities = [5:5:95 100];
end
if nargin<3 || isempty(subsampling)
    subsampling = '420';
end
if nargin<4 || isempty(outputDirectory)
    outputDirectory = fullfile(fileparts(fileparts(mfilename('fullpath'))),'results');
end
if ~isfolder(outputDirectory)
    mkdir(outputDirectory);
end
qualities = qualities(:);
validateattributes(qualities,{'numeric'},{'vector','integer','>=',1,'<=',100});
subsampling = validatestring(subsampling,{'444','422','420'});

rgb = imread(imagePath);
assert(size(rgb,3)==3,'jpeg:Input','需要彩色 PNG（data/demo_photo_1024_page.png）。');

tempDirectory = fullfile(outputDirectory,'qf_value_tmp');
if ~isfolder(tempDirectory)
    mkdir(tempDirectory);
end

count = numel(qualities);
fileBytes = zeros(count,1);
bppValues = zeros(count,1);
psnrValues = zeros(count,1);
ssimValues = zeros(count,1);
compression = zeros(count,1);
for level = 1:count
    quality = qualities(level);
    filePath = fullfile(tempDirectory,sprintf('qf%03d.jpg',quality));
    info = jpeg_encode_color(rgb,filePath,quality,subsampling);
    decoded = jpeg_decode_color(filePath);
    metrics = image_metrics(rgb,decoded);
    fileBytes(level) = info.fileBytes;
    bppValues(level) = info.bpp;
    psnrValues(level) = metrics.psnr;
    compression(level) = info.compressionRatio;
    % SSIM 与 PSNR 并列导出：PSNR 只看像素误差，SSIM 更贴近“看不看得出”
    ssimValues(level) = ssim_index(rgb,decoded);
    delete(filePath);
end
rmdir(tempDirectory,'s');

deltaPSNR = [NaN; diff(psnrValues)];
deltaBytesPercent = [NaN; 100*(fileBytes(2:end)./fileBytes(1:end-1)-1)];
dbPer10 = deltaPSNR./deltaBytesPercent*10;
bytesPerDB = deltaBytesPercent./deltaPSNR;

measurements = table(qualities,bppValues,fileBytes,compression,psnrValues,ssimValues, ...
    deltaPSNR,deltaBytesPercent,dbPer10,bytesPerDB, ...
    'VariableNames',{'Quality','BPP','FileBytes','CompressionRatio','PSNR','SSIM', ...
    'DeltaPSNR','DeltaBytesPercent','DBPer10Percent','BytesPercentPerDB'});
writetable(measurements,fullfile(outputDirectory,'qf_value.csv'));

% 答辩图：左 = PSNR–bpp 曲线（标 QF 80），右 = 曲线斜率（dB / 倍频程）
qf_value_plot(measurements,fullfile(outputDirectory,'figures','08_qf_value.png'));

best = find(qualities==80,1);
if ~isempty(best)
    fprintf('QF=80: %.1f KB, bpp %.3f, PSNR %.2f dB, 压缩比 %.1fx\n', ...
        fileBytes(best)/1024,bppValues(best),psnrValues(best),compression(best));
end
fprintf('written %s\n',fullfile(outputDirectory,'qf_value.csv'));
end
