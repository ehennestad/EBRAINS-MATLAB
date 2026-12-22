classdef GetTokenInfoTest < ebrains.test.iam.TokenClientTestCase
    % GetTokenInfoTest - Unit tests for ebrains.getTokenInfo
    %
    % Mock clients holding unsigned test tokens are installed where
    % instance() looks for the singletons.

    methods (TestMethodSetup)
        function installTokenlessClientCredentialsClient(testCase)
            % getTokenClient asks the client-credentials singleton first;
            % a mock there keeps the tests to the mocks.
            testCase.installSingleton(testCase.ClientCredentialsSingletonName, ...
                ebrains.mocks.MockClientCredentialsFlowTokenClient());
        end
    end

    methods (Test)
        function testReturnsTheClaimsOfTheActiveToken(testCase)
            claims = struct('sub', 'subject-1', 'exp', 4102444800);
            client = ebrains.mocks.MockDeviceFlowTokenClient();
            client.seedTokens(ebrains.mocks.makeTestJwt(claims), "refresh-0", 7200);
            testCase.installSingleton(testCase.DeviceFlowSingletonName, client);

            info = ebrains.getTokenInfo();

            testCase.verifyEqual(info, claims);
        end

        function testReturnsTheClaimsOfARenewedToken(testCase)
            claims = struct('sub', 'service-1', 'exp', 4102444800);
            client = ebrains.mocks.MockClientCredentialsFlowTokenClient("service", "secret");
            client.seedToken(ebrains.mocks.makeTestJwt(struct('sub', 'stale')), -60);
            client.addTokenResponse(struct( ...
                'access_token', char(ebrains.mocks.makeTestJwt(claims)), 'expires_in', 3600));
            testCase.installSingleton(testCase.ClientCredentialsSingletonName, client);

            [~, info] = evalc('ebrains.getTokenInfo()'); % the client prints that it fetched a token

            testCase.verifyEqual(info, claims);
        end

        function testErrorsOnATokenThatIsNotAJwt(testCase)
            client = ebrains.mocks.MockDeviceFlowTokenClient();
            client.seedTokens("not-a-jwt", "refresh-0", 7200);
            testCase.installSingleton(testCase.DeviceFlowSingletonName, client);

            testCase.verifyError(@() ebrains.getTokenInfo(), 'EBRAINS:IAM:MalformedToken');
        end

        function testReturnsTheClaimsOfTheTokenOfTheEnvironment(testCase)
            prodClaims = struct('sub', 'subject-prod', 'exp', 4102444800);
            intClaims = struct('sub', 'subject-int', 'exp', 4102444800);

            prodClient = ebrains.mocks.MockDeviceFlowTokenClient();
            prodClient.seedTokens(ebrains.mocks.makeTestJwt(prodClaims), "refresh-prod", 7200);
            testCase.installSingleton(testCase.DeviceFlowSingletonName, prodClient);

            ebrains.useEnvironment("int")
            intClient = ebrains.mocks.MockDeviceFlowTokenClient();
            intClient.seedTokens(ebrains.mocks.makeTestJwt(intClaims), "refresh-int", 7200);
            testCase.installSingleton(testCase.IntDeviceFlowSingletonName, intClient);

            testCase.verifyEqual(ebrains.getTokenInfo(), intClaims);

            ebrains.useEnvironment("prod")
            testCase.verifyEqual(ebrains.getTokenInfo(), prodClaims);
        end
    end
end
