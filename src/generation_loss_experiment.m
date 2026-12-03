function results = generation_loss_experiment(rounds, quality, outputDirectory)
%GENERATION_LOSS_EXPERIMENT 固定量化表反复编解码，量化有损压缩的代际损失。
%   RESULTS = GENERATION_LOSS_EXPERIMENT() 用 1024×1024 无损 PNG 作第 0 代，
%   以 QF=85、4:2:0 连续编解码 100 轮，每轮把上一轮的解码结果重新编码。
%   这正是微信/相册反复转发时的链路：每一跳都过一次量化器，误差逐代累积。
%
%   RESULTS = GENERATION_LOSS_EXPERIMENT(ROUNDS,QUALITY,OUTPUTDIRECTORY) 可改轮数、
%   量化质量因子（1~100）与输出目录。QUALITY 为标量。
%
%   输出（OUTPUTDIRECTORY/generation_loss/）：
%     gen_XXX_qYYY_420.jpg  每一代实际写盘的码流
%     generation_loss.csv   逐代字节数、bpp、PSNR/MAE、相对上一代的新增失真、块效应
%     generation_loss.png   三条曲线：PSNR、字节数、相邻代 PSNR
%
%   编码/解码一律走本项目自编的 jpeg_encode_color / jpeg_decode_color，
%   与网页演示台和 results/ 里其他实验同一套 T.81 实现，不引入第三方编码器。
if nargin<1 || isempty(rounds)
    rounds = 100;
end
if nargin<2 || isempty(quality)
    quality = 85;
end
projectRoot = fileparts(fileparts(mfilename('fullpath')));
if nargin<3 || isempty(outputDirectory)
    outputDirectory = fullfile(projectRoot,'results');
end
directory = fullfile(outputDirectory,'generation_loss');
if ~isfolder(directory)
    mkdir(directory);
end

seedPath = fullfile(projectRoot,'data','demo_photo_1024_page.png');
assert(isfile(seedPath),'jpeg:MissingInput','缺少无损输入 %s。',seedPath);
seed = imread(seedPath);
assert(isa(seed,'uint8') && size(seed,3)==3,'jpeg:Input','输入必须是 8 位 RGB。');

fprintf('代际损失：%d 轮，QF=%d，4:2:0，输入 %d×%d\n', ...
    rounds,quality,size(seed,2),size(seed,1));

recordCount = rounds;
generation = (1:rounds)';
bytes = zeros(recordCount,1);
bpp = zeros(recordCount,1);
psnrSeed = zeros(recordCount,1);
maeSeed = zeros(recordCount,1);
psnrPrevious = zeros(recordCount,1);
blockiness = zeros(recordCount,1);
changed = false(recordCount,1);
elapsed = zeros(recordCount,1);

image = seed;
previous = seed;
started = tic;
for k = 1:rounds
    jpgPath = fullfile(directory,sprintf('gen_%03d_q%03d_420.jpg',k,quality));
    roundClock = tic;
    jpeg_encode_color(image,jpgPath,quality,'420');
    decoded = jpeg_decode_color(jpgPath);
    elapsed(k) = toc(roundClock);

    listing = dir(jpgPath);
    bytes(k) = listing.bytes;
    bpp(k) = 8*listing.bytes/(size(seed,1)*size(seed,2));

    metrics = image_metrics(seed,decoded);
    psnrSeed(k) = metrics.psnr;
    maeSeed(k) = metrics.mae;
    psnrPrevious(k) = image_metrics(previous,decoded).psnr;
    blockiness(k) = blockiness_ratio(decoded);
    changed(k) = ~isequal(previous,decoded);

    image = decoded;
    previous = decoded;

    if mod(k,10)==0 || k==1 || k==rounds
        fprintf('  第 %3d 代：%7d B（%.3f bpp）PSNR %.3f dB，MAE %.4f，块效应 %.3f\n', ...
            k,bytes(k),bpp(k),psnrSeed(k),maeSeed(k),blockiness(k));
    end
end
totalSeconds = toc(started);

results = table(generation,bytes,bpp,psnrSeed,maeSeed,psnrPrevious,blockiness,changed,elapsed, ...
    'VariableNames',{'Generation','Bytes','BitsPerPixel','PSNRToSeed_dB','MAEToSeed', ...
    'PSNRToPrevious_dB','Blockiness','PixelsChanged','RoundSeconds'});
results.Properties.VariableDescriptions = { ...
    '第几代，第1代由无损原图编码而来','该代 JPEG 文件字节数','每像素比特数', ...
    '相对第0代（无损原图）的 PSNR，越大越好','相对第0代的平均绝对误差', ...
    '相对上一代的 PSNR，衡量这一代新增了多少失真','8×8 块边界梯度与块内梯度之比，越大块效应越明显', ...
    '像素是否与上一代不同（false 表示该代没有新增损失）','该代编解码耗时'};
csvPath = fullfile(directory,'generation_loss.csv');
writetable(results,csvPath);

figure('Visible','off','Position',[100 100 1100 780]);
subplot(3,1,1);
plot(generation,psnrSeed,'-o','MarkerSize',3,'LineWidth',1.2);
grid on; xlabel('代次'); ylabel('PSNR / dB');
title(sprintf('相对无损原图的质量（QF=%d，4:2:0，%d 代）',quality,rounds));
subplot(3,1,2);
plot(generation,bytes/1024,'-o','MarkerSize',3,'LineWidth',1.2);
grid on; xlabel('代次'); ylabel('文件大小 / KB');
title('每代码流大小');
subplot(3,1,3);
plot(generation,psnrPrevious,'-o','MarkerSize',3,'LineWidth',1.2);
grid on; xlabel('代次'); ylabel('PSNR / dB');
title('相对上一代的新增失真（越高说明这一代几乎没再损失）');
pngPath = fullfile(directory,'generation_loss.png');
print(gcf,pngPath,'-dpng','-r120');
close(gcf);

loss = psnrSeed(1)-psnrSeed(end);
fprintf('完成：%d 代，用时 %.1f s。\n',rounds,totalSeconds);
fprintf('  第 1 代 PSNR %.3f dB -> 第 %d 代 %.3f dB，累计下降 %.3f dB\n', ...
    psnrSeed(1),rounds,psnrSeed(end),loss);
fprintf('  文件 %d B -> %d B（%+.2f%%），像素有变化的代次 %d/%d\n', ...
    bytes(1),bytes(end),100*(bytes(end)-bytes(1))/bytes(1),sum(changed),rounds);
fprintf('  CSV: %s\n  PNG: %s\n',csvPath,pngPath);
end

function value = blockiness_ratio(rgb)
%BLOCKINESS_RATIO 8×8 块边界平均梯度与块内平均梯度的比值。
%   与 web 演示台和 Python 侧口径一致：只在灰度上进行，越大说明块效应越明显。
gray = 0.299*double(rgb(:,:,1))+0.587*double(rgb(:,:,2))+0.114*double(rgb(:,:,3));
vertical = abs(diff(gray,1,2));
horizontal = abs(diff(gray,1,1));
columnIndex = 1:size(vertical,2);
rowIndex = 1:size(horizontal,1);
onVertical = mod(columnIndex,8)==0;
onHorizontal = mod(rowIndex,8)==0;
inner = (mean(vertical(:,~onVertical),'all')+mean(horizontal(~onHorizontal,:),'all'))/2;
outer = (mean(vertical(:,onVertical),'all')+mean(horizontal(onHorizontal,:),'all'))/2;
value = outer/inner;
end
