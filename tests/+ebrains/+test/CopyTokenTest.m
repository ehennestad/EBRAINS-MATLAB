classdef CopyTokenTest < ebrains.test.iam.TokenClientTestCase
    % CopyTokenTest - Unit tests for ebrains.copyToken
    %
    % Mock clients are installed where instance() looks for the singletons.
    % They record what is written to the clipboard, so the clipboard of the
    % session keeps its content.

    methods (TestMethodSetup)
        function installTokenlessClientCredentialsClient(testCase)
            % getTokenClient asks the client-credentials singleton first;
            % a mock there keeps the tests to the mocks.
            testCase.installSingleton(testCase.ClientCredentialsSingletonName, ...
                ebrains.mocks.MockClientCredentialsFlowTokenClient());
        end
    end

    methods (Test)
        function testCopiesTheActiveToken(testCase)
            client = ebrains.mocks.MockDeviceFlowTokenClient();
            client.seedTokens("access-0", "refresh-0", 7200);
            testCase.installSingleton(testCase.DeviceFlowSingletonName, client);

            ebrains.copyToken();

            testCase.verifyEqual(client.ClipboardTexts, "access-0");
        end

        function testCopiesTheTokenOfTheClientThatGetTokenClientReturns(testCase)
            deviceClient = ebrains.mocks.MockDeviceFlowTokenClient();
            deviceClient.seedTokens("device-token", "refresh-0", 7200);
            testCase.installSingleton(testCase.DeviceFlowSingletonName, deviceClient);

            serviceClient = ebrains.mocks.MockClientCredentialsFlowTokenClient();
            serviceClient.seedToken("service-token", 7200);
            testCase.installSingleton(testCase.ClientCredentialsSingletonName, serviceClient);

            ebrains.copyToken();

            testCase.verifyEqual(serviceClient.ClipboardTexts, "service-token");
            testCase.verifyEmpty(deviceClient.ClipboardTexts);
        end

        function testRenewsAnExpiredTokenBeforeCopying(testCase)
            % An expired token is refused by every service, so a copy of
            % it is of no use outside MATLAB.
            client = ebrains.mocks.MockClientCredentialsFlowTokenClient("service", "secret");
            client.seedToken("stale", -60);
            client.addTokenResponse(struct('access_token', 'fresh', 'expires_in', 3600));
            testCase.installSingleton(testCase.ClientCredentialsSingletonName, client);

            evalc('ebrains.copyToken()'); % the client prints that it fetched a token

            testCase.verifyEqual(client.ClipboardTexts, "fresh");
        end

        function testCopiesTheTokenOfTheEnvironment(testCase)
            prodClient = ebrains.mocks.MockDeviceFlowTokenClient();
            prodClient.seedTokens("access-prod", "refresh-prod", 7200);
            testCase.installSingleton(testCase.DeviceFlowSingletonName, prodClient);

            ebrains.useEnvironment("int")
            intClient = ebrains.mocks.MockDeviceFlowTokenClient();
            intClient.seedTokens("access-int", "refresh-int", 7200);
            testCase.installSingleton(testCase.IntDeviceFlowSingletonName, intClient);

            ebrains.copyToken();

            testCase.verifyEqual(intClient.ClipboardTexts, "access-int");
            testCase.verifyEmpty(prodClient.ClipboardTexts);
        end
    end
end
